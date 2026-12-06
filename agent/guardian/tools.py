"""
Ferramentas (action groups) do DevOps Guardian.

Cada função é determinística e pode ser chamada de três jeitos:
  - direto pela CLI (modo "rules", sem IA);
  - pelo agente, quando o modelo do Bedrock decide usar a ferramenta;
  - por uma Lambda de action group de um Bedrock Agent (contrato em agent/openapi.yaml).
"""

import re
from dataclasses import asdict, dataclass

SEVERITY_RANK = {"high": 3, "medium": 2, "low": 1, "info": 0}


@dataclass
class Finding:
    rule: str
    severity: str
    file: str
    message: str
    line: str = ""


# -----------------------------------------------------------------------------
# analyze_pr
# -----------------------------------------------------------------------------
_SECRET_PATTERNS = [
    (re.compile(r"\b(AKIA|ASIA)[A-Z0-9]{16}\b"), "chave de acesso AWS"),
    (re.compile(r"aws_secret_access_key\s*=\s*\S{20,}", re.I), "aws_secret_access_key"),
    (re.compile(r"-----BEGIN (RSA |OPENSSH |EC )?PRIVATE KEY-----"), "chave privada"),  # guardian:ignore (padrão da regra)
    (re.compile(r"(PASSWORD|SENHA)\s*[=:]\s*(?!changeme|\*+|\$\{|<|placeholder)[^\s\"']{6,}", re.I), "senha em texto"),
]
# Linhas com esta marca são ignoradas pelas regras de conteúdo (como o
# "# noqa" do Python): use só quando o padrão é proposital, por exemplo o
# próprio código das regras ou fixtures de teste. Não vale para arquivos
# proibidos (FORBIDDEN_FILE), que são bloqueados sempre.
IGNORE_MARKER = "guardian:ignore"

_FORBIDDEN_FILES = re.compile(r"(^|/)(terraform\.tfstate(\.backup)?|[^/]*\.tfvars|\.env)$")
_CODE_FILE = re.compile(r"\.(py|js|ts|sh)$")
_TEST_FILE = re.compile(r"(^|/)tests?/|\.test\.js$|(^|/)test_[^/]*\.py$")


def parse_unified_diff(diff_text):
    """Devolve {arquivo: {"added": [linhas], "removed": [linhas]}} a partir de um git diff."""
    files, current = {}, None
    for raw in diff_text.splitlines():
        if raw.startswith("diff --git "):
            match = re.match(r"diff --git a/(.+?) b/(.+)$", raw)
            current = match.group(2) if match else None
            if current:
                files.setdefault(current, {"added": [], "removed": []})
        elif current is None or raw.startswith(("+++", "---", "@@", "index ")):
            continue
        elif raw.startswith("+"):
            files[current]["added"].append(raw[1:])
        elif raw.startswith("-"):
            files[current]["removed"].append(raw[1:])
    return files


def analyze_pr(diff_text, large_pr_lines=500):
    """Aponta riscos de um diff. Devolve risco geral (high/medium/low/none) e os achados."""
    files = parse_unified_diff(diff_text)
    findings = []

    for path, change in files.items():
        added = [line for line in change["added"] if IGNORE_MARKER not in line]

        if _FORBIDDEN_FILES.search(path):
            findings.append(Finding("FORBIDDEN_FILE", "high", path, "arquivo que nunca deve ser versionado (state, tfvars ou .env)"))

        for line in added:
            for pattern, label in _SECRET_PATTERNS:
                if pattern.search(line):
                    findings.append(Finding("SECRET", "high", path, f"possível segredo no diff: {label}", line.strip()[:80]))

        if path.endswith("modules/compute/user_data.sh") and (added or change["removed"]):
            findings.append(Finding("EC2_RESTART", "high", path,
                                    "mudar o user_data para e religa a EC2: o IP público muda e o Moodle fica fora até o sync-wwwroot rodar"))

        if path.endswith(".tf"):
            for line in added:
                if "0.0.0.0/0" in line:
                    findings.append(Finding("OPEN_CIDR", "medium", path, "regra aberta para a internet: confirme que é só a porta 80", line.strip()))
                if re.search(r"skip_final_snapshot\s*=\s*true|force_destroy\s*=\s*true|deletion_protection\s*=\s*false", line):
                    findings.append(Finding("DESTRUCTIVE_SETTING", "medium", path, "configuração que permite apagar dados sem volta", line.strip()))
                if re.search(r"publicly_accessible\s*=\s*true", line):
                    findings.append(Finding("PUBLIC_DB", "high", path, "banco exposto à internet", line.strip()))

        for line in added:
            if re.search(r"image:\s*\S+:latest\b|FROM\s+\S+:latest\b", line):  # guardian:ignore (padrão da regra)
                findings.append(Finding("LATEST_TAG", "medium", path, "tag :latest impede rollback previsível; use uma versão fixa", line.strip()))

        if path.startswith(".github/workflows/"):
            findings.append(Finding("PIPELINE_CHANGE", "info", path, "mudança de pipeline: exige aprovação do CODEOWNER"))

    code_changed = [p for p in files if _CODE_FILE.search(p) and not _TEST_FILE.search(p)]
    tests_changed = [p for p in files if _TEST_FILE.search(p)]
    if code_changed and not tests_changed:
        findings.append(Finding("NO_TESTS", "low", ", ".join(code_changed[:3]), "código alterado sem nenhum teste alterado"))

    total_added = sum(len(c["added"]) for c in files.values())
    if total_added > large_pr_lines:
        findings.append(Finding("LARGE_PR", "low", "*", f"PR grande ({total_added} linhas adicionadas): considere dividir"))

    worst = max((SEVERITY_RANK[f.severity] for f in findings), default=-1)
    risk = {3: "high", 2: "medium", 1: "low"}.get(worst, "none")
    return {
        "risk": risk,
        "files_changed": len(files),
        "lines_added": total_added,
        "findings": [asdict(f) for f in sorted(findings, key=lambda f: -SEVERITY_RANK[f.severity])],
    }


# -----------------------------------------------------------------------------
# detect_drift
# -----------------------------------------------------------------------------
_IGNORED_DRIFT_ATTRS = {"tags_all", "timeouts"}


def _changed_attributes(before, after):
    before, after = before or {}, after or {}
    keys = set(before) | set(after)
    return sorted(k for k in keys if k not in _IGNORED_DRIFT_ATTRS and before.get(k) != after.get(k))


def detect_drift(plan_json):
    """
    Lê a saída de `terraform show -json <plano>` e separa:
      - drift: o que mudou na AWS por fora do Terraform (resource_drift);
      - mudanças planejadas: o que o próximo apply faria (resource_changes).
    """
    drift = []
    for item in plan_json.get("resource_drift", []):
        change = item.get("change", {})
        drift.append({
            "address": item.get("address"),
            "actions": change.get("actions", []),
            "attributes": _changed_attributes(change.get("before"), change.get("after")),
        })

    planned = {"create": [], "update": [], "delete": [], "replace": []}
    for item in plan_json.get("resource_changes", []):
        actions = item.get("change", {}).get("actions", [])
        if actions == ["no-op"] or actions == ["read"]:
            continue
        if "delete" in actions and "create" in actions:
            planned["replace"].append(item["address"])
        elif "delete" in actions:
            planned["delete"].append(item["address"])
        elif "create" in actions:
            planned["create"].append(item["address"])
        elif "update" in actions:
            planned["update"].append(item["address"])

    destructive = planned["delete"] + planned["replace"]
    if destructive:
        status, severity = "destructive_changes", "high"
    elif drift:
        status, severity = "drift_detected", "medium"
    elif any(planned.values()):
        status, severity = "pending_changes", "low"
    else:
        status, severity = "in_sync", "none"

    return {"status": status, "severity": severity, "drift": drift, "planned": planned}


# -----------------------------------------------------------------------------
# generate_runbook
# -----------------------------------------------------------------------------
def generate_runbook(incident):
    """Monta um runbook no template da Aula 12 a partir dos dados de um incidente."""
    def bullets(items, prefix="- "):
        return "\n".join(f"{prefix}{i}" for i in items) if items else f"{prefix}(preencher)"

    diagnosis = "\n".join(
        f"{n}. {step['description']}\n   ```bash\n   {step['command']}\n   ```" if step.get("command") else f"{n}. {step['description']}"
        for n, step in enumerate(incident.get("diagnosis", []), start=1)
    ) or "1. (preencher)"

    return f"""# Runbook: {incident['title']}

> Gerado pelo DevOps Guardian a partir de {incident.get('source', 'um incidente registrado')}. Revisar antes de usar em produção.

## Trigger
{bullets(incident.get('triggers', []))}

## Severidade: {incident.get('severity', 'P3')}

## Diagnóstico (< 2 min)
{diagnosis}

## Ação Imediata
{bullets(incident.get('actions', []))}

## Ação via Feature Flag (se aplicável)
{incident.get('feature_flag', 'Não se aplica.')}

## Verificação
{bullets(incident.get('verification', []), '- [ ] ')}

## Escalação
{bullets(incident.get('escalation', []))}

## Evidência
{incident.get('evidence', '(sem evidência anexada)')}
"""
