"""
DevOps Guardian — agente que usa o Amazon Bedrock (Converse API com tool use).

O modelo recebe a tarefa ("revise este PR", "verifique drift") e decide quais
ferramentas chamar; o agente executa a ferramenta localmente, devolve o
resultado ao modelo e repete até o modelo responder em texto. As ferramentas
são as mesmas de guardian/tools.py.

Sem acesso ao Bedrock (caso do Learner Lab: AccessDeniedException), o agente
roda a ferramenta da tarefa diretamente e formata o resultado ("modo regras").
A saída indica sempre qual modo foi usado.
"""

import json

from . import tools

SYSTEM_PROMPT = (
    "Você é o DevOps Guardian do projeto Moodle (EC2 + Docker + RDS PostgreSQL na AWS, "
    "Terraform, GitHub Actions). Use as ferramentas para obter fatos antes de opinar. "
    "Responda em português, em markdown curto: risco geral, os 3 pontos mais importantes "
    "e uma recomendação objetiva (aprovar, aprovar com ressalvas ou bloquear)."
)

TOOL_SPECS = [
    {
        "toolSpec": {
            "name": "analyze_pr",
            "description": "Analisa um git diff e aponta riscos: segredos, arquivos proibidos, restart de EC2, CIDR aberto, tag latest, falta de testes.",
            "inputSchema": {"json": {"type": "object", "properties": {"diff": {"type": "string"}}, "required": ["diff"]}},
        }
    },
    {
        "toolSpec": {
            "name": "detect_drift",
            "description": "Lê o JSON de `terraform show -json` e informa drift (mudanças feitas fora do Terraform) e mudanças destrutivas planejadas.",
            "inputSchema": {"json": {"type": "object", "properties": {"plan": {"type": "object"}}, "required": ["plan"]}},
        }
    },
    {
        "toolSpec": {
            "name": "generate_runbook",
            "description": "Gera um runbook em markdown no template do projeto a partir dos dados de um incidente.",
            "inputSchema": {"json": {"type": "object", "properties": {"incident": {"type": "object"}}, "required": ["incident"]}},
        }
    },
]


def run_tool(name, tool_input):
    if name == "analyze_pr":
        return tools.analyze_pr(tool_input["diff"])
    if name == "detect_drift":
        return tools.detect_drift(tool_input["plan"])
    if name == "generate_runbook":
        return {"markdown": tools.generate_runbook(tool_input["incident"])}
    raise ValueError(f"ferramenta desconhecida: {name}")


class DevOpsGuardian:
    def __init__(self, bedrock_client=None, model_id="us.anthropic.claude-haiku-4-5-20251001-v1:0", max_turns=5):
        self.bedrock = bedrock_client
        self.model_id = model_id
        self.max_turns = max_turns

    def run(self, task, tool_name, tool_input):
        """Executa a tarefa. Tenta o Bedrock; se falhar, usa a ferramenta direto."""
        if self.bedrock is not None:
            try:
                return self._run_with_bedrock(task, tool_input)
            except Exception as exc:  # noqa: BLE001 — qualquer falha do Bedrock vira modo regras
                fallback_reason = f"{type(exc).__name__}: {exc}"
        else:
            fallback_reason = "Bedrock não configurado"
        result = run_tool(tool_name, tool_input)
        return {"mode": "rules", "fallback_reason": fallback_reason, "tool": tool_name, "result": result, "text": None}

    def _run_with_bedrock(self, task, tool_input):
        content = [{"text": task}, {"text": "Dados para as ferramentas:\n" + json.dumps(tool_input, ensure_ascii=False)[:20000]}]
        messages = [{"role": "user", "content": content}]
        tool_calls = []
        for _ in range(self.max_turns):
            response = self.bedrock.converse(
                modelId=self.model_id,
                system=[{"text": SYSTEM_PROMPT}],
                messages=messages,
                toolConfig={"tools": TOOL_SPECS},
                inferenceConfig={"maxTokens": 1200, "temperature": 0.2},
            )
            message = response["output"]["message"]
            messages.append(message)
            if response.get("stopReason") != "tool_use":
                text = "".join(block.get("text", "") for block in message["content"])
                return {"mode": "bedrock", "tool_calls": tool_calls, "text": text, "result": None}

            results = []
            for block in message["content"]:
                if "toolUse" not in block:
                    continue
                use = block["toolUse"]
                tool_calls.append(use["name"])
                try:
                    output = run_tool(use["name"], use["input"])
                    results.append({"toolResult": {"toolUseId": use["toolUseId"], "content": [{"json": output}]}})
                except Exception as exc:  # noqa: BLE001 — erro da ferramenta volta para o modelo
                    results.append({"toolResult": {"toolUseId": use["toolUseId"], "content": [{"text": str(exc)}], "status": "error"}})
            messages.append({"role": "user", "content": results})
        raise RuntimeError(f"o modelo não concluiu em {self.max_turns} turnos")


# -----------------------------------------------------------------------------
# Formatação em markdown (comentário de PR / relatório)
# -----------------------------------------------------------------------------
_ICON = {"high": "🔴", "medium": "🟠", "low": "🟡", "info": "🔵", "none": "🟢"}


def format_review(output):
    header = "## 🛡️ DevOps Guardian — revisão do PR\n\n"
    if output["mode"] == "bedrock":
        return header + output["text"] + f"\n\n<sub>modo: Bedrock ({', '.join(output['tool_calls']) or 'sem ferramentas'})</sub>\n"
    review = output["result"]
    lines = [header, f"**Risco geral:** {_ICON[review['risk']]} `{review['risk']}` — "
             f"{review['files_changed']} arquivo(s), +{review['lines_added']} linhas\n"]
    if review["findings"]:
        lines.append("| | Regra | Arquivo | O que conferir |\n|---|---|---|---|")
        for f in review["findings"]:
            lines.append(f"| {_ICON[f['severity']]} | `{f['rule']}` | `{f['file']}` | {f['message']} |")
    else:
        lines.append("Nenhum risco encontrado pelas regras.")
    verdict = {"high": "**Bloquear** até resolver os itens vermelhos.",
               "medium": "**Aprovar com ressalvas**: justificar os itens laranja no PR.",
               "low": "**Aprovar**; itens amarelos são sugestões.",
               "none": "**Aprovar.**"}[review["risk"]]
    lines.append(f"\n**Recomendação:** {verdict}")
    lines.append(f"\n<sub>modo: regras (Bedrock indisponível: {output['fallback_reason'][:120]})</sub>\n")
    return "\n".join(lines)


def format_drift(output):
    if output["mode"] == "bedrock":
        return "## 🛡️ DevOps Guardian — drift\n\n" + output["text"]
    d = output["result"]
    lines = ["## 🛡️ DevOps Guardian — drift de infraestrutura\n",
             f"**Status:** {_ICON[d['severity']]} `{d['status']}`\n"]
    if d["drift"]:
        lines.append("**Mudou na AWS por fora do Terraform:**\n")
        for item in d["drift"]:
            attrs = ", ".join(item["attributes"][:8]) or "(atributos não detalhados)"
            lines.append(f"- `{item['address']}`: {attrs}")
    for action in ("replace", "delete", "update", "create"):
        if d["planned"][action]:
            lines.append(f"\n**O próximo apply faria `{action}`:** " + ", ".join(f"`{a}`" for a in d["planned"][action]))
    lines.append(f"\n<sub>modo: regras ({output['fallback_reason'][:120]})</sub>\n")
    return "\n".join(lines)
