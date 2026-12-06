"""
aiops_analyzer — Lambda de AIOps do Moodle (Aula 12).

Recebe um alarme do CloudWatch via SNS, busca os últimos 60 minutos da
métrica que disparou e devolve uma análise com:

    severidade (P1..P4), causa provável, evidências, ação imediata,
    se rollback é recomendado e o runbook a seguir.

A análise é feita pelo Amazon Bedrock (Converse API). Se o Bedrock não
estiver disponível (Learner Lab sem acesso ao modelo, timeout, etc.), a
Lambda usa uma análise por regras com o mesmo formato de saída. Assim o
alerta nunca chega "cru" para quem está de plantão.

A saída vai para o CloudWatch Logs em JSON (uma linha), fácil de filtrar
com Logs Insights:  fields @timestamp, analysis.severity, analysis.source
"""

import json
import os
from datetime import datetime, timedelta, timezone

RUNBOOK_BASE_URL = os.environ.get("RUNBOOK_BASE_URL", "docs/runbooks")

RUNBOOKS = {
    "moodle": "RB-01-moodle-fora-do-ar.md",
    "database": "RB-02-banco-indisponivel.md",
    "deploy": "RB-03-deploy-com-falha.md",
}

SEVERITY_ORDER = ["P1", "P2", "P3", "P4"]

PROMPT_TEMPLATE = """Você é um engenheiro SRE de plantão para uma plataforma Moodle
(EC2 com Docker + RDS PostgreSQL na AWS). Um alarme do CloudWatch disparou.

Alarme: {alarm_name}
Descrição: {description}
Estado: {old_state} -> {new_state}
Motivo: {reason}
Métrica: {namespace}/{metric_name} ({dimensions})
Últimos valores (mais antigo -> mais recente): {datapoints}

Responda SOMENTE com um JSON válido, sem texto fora dele, com as chaves:
  "severity": "P1" | "P2" | "P3" | "P4",
  "probable_cause": string curta,
  "evidence": lista com até 3 strings,
  "immediate_action": string,
  "rollback_recommended": true | false,
  "runbook": um de {runbooks}
Regra: só recomende rollback se houver indício de que um deploy recente
causou o problema. Escreva em português."""


# -----------------------------------------------------------------------------
# Parsing do evento
# -----------------------------------------------------------------------------
def parse_alarm(event):
    """Extrai o alarme do envelope SNS. Aceita também o alarme puro (testes)."""
    if "Records" in event:
        message = event["Records"][0]["Sns"]["Message"]
        alarm = json.loads(message) if isinstance(message, str) else message
    else:
        alarm = event

    trigger = alarm.get("Trigger", {}) or {}
    metric_name = trigger.get("MetricName")
    namespace = trigger.get("Namespace")
    dimensions = trigger.get("Dimensions") or []

    # Alarmes de anomalia (metric math) não trazem MetricName no topo
    if not metric_name:
        for query in trigger.get("Metrics", []) or []:
            stat = query.get("MetricStat")
            if stat:
                metric = stat["Metric"]
                metric_name = metric.get("MetricName")
                namespace = metric.get("Namespace")
                dimensions = metric.get("Dimensions") or []
                break

    return {
        "alarm_name": alarm.get("AlarmName", "desconhecido"),
        "description": alarm.get("AlarmDescription", ""),
        "old_state": alarm.get("OldStateValue", "?"),
        "new_state": alarm.get("NewStateValue", "?"),
        "reason": alarm.get("NewStateReason", ""),
        "metric_name": metric_name or "desconhecida",
        "namespace": namespace or "desconhecido",
        "dimensions": [
            {"Name": d.get("name") or d.get("Name"), "Value": d.get("value") or d.get("Value")}
            for d in dimensions
        ],
    }


# -----------------------------------------------------------------------------
# Análise por regras (fallback determinístico)
# -----------------------------------------------------------------------------
def _trend(values):
    if len(values) < 2:
        return "estável"
    delta = values[-1] - values[0]
    if delta > 0.2 * max(abs(values[0]), 1):
        return "subindo"
    if delta < -0.2 * max(abs(values[0]), 1):
        return "caindo"
    return "estável"


def rule_based_analysis(alarm, datapoints):
    """Classifica o alarme sem IA. Determinístico: usado no fallback e nos testes."""
    name = alarm["alarm_name"].lower()
    metric = alarm["metric_name"]
    state = alarm["new_state"]
    values = [round(v, 2) for v in datapoints]
    trend = _trend(values)
    evidence = [f"{alarm['namespace']}/{metric} em {state}"]
    if values:
        evidence.append(f"últimos valores: {values[-5:]} (tendência {trend})")

    if state == "OK":
        return {
            "severity": "P4",
            "probable_cause": "Métrica voltou ao normal",
            "evidence": evidence,
            "immediate_action": "Nenhuma. Registrar a duração do incidente para o cálculo de MTTR.",
            "rollback_recommended": False,
            "runbook": RUNBOOKS["moodle"],
        }

    if metric == "StatusCheckFailed":
        return {
            "severity": "P1",
            "probable_cause": "EC2 do Moodle falhou no status check (SO, rede ou hardware)",
            "evidence": evidence + ["Moodle provavelmente inacessível para todos os usuários"],
            "immediate_action": "Reiniciar a instância (aws ec2 reboot-instances). Se persistir, recriar via terraform apply -replace.",
            "rollback_recommended": False,
            "runbook": RUNBOOKS["moodle"],
        }

    if alarm["namespace"] == "AWS/RDS" and metric == "FreeStorageSpace":
        return {
            "severity": "P2",
            "probable_cause": "Disco do RDS acabando (logs, sessões ou arquivos no banco)",
            "evidence": evidence,
            "immediate_action": "Aumentar allocated_storage no Terraform e aplicar; limpar a tabela de logs do Moodle.",
            "rollback_recommended": False,
            "runbook": RUNBOOKS["database"],
        }

    if alarm["namespace"] == "AWS/RDS":
        return {
            "severity": "P2",
            "probable_cause": "Banco sobrecarregado (consultas pesadas, cron do Moodle ou relatórios)",
            "evidence": evidence,
            "immediate_action": "Verificar conexões e consultas lentas no RDS; pausar o cron do Moodle se ele estiver concorrendo.",
            "rollback_recommended": False,
            "runbook": RUNBOOKS["database"],
        }

    if metric == "CPUUtilization":
        anomaly = "anomaly" in name
        severity = "P2" if (values and values[-1] >= 90) else "P3"
        cause = (
            "CPU fora do padrão aprendido para este horário"
            if anomaly
            else "CPU alta sustentada na EC2 do Moodle"
        )
        return {
            "severity": severity,
            "probable_cause": cause + " (pico de acessos, cron pesado ou versão nova mais custosa)",
            "evidence": evidence,
            "immediate_action": "Conferir se houve deploy recente (deploy-history.log). Se sim e a CPU subiu logo depois, fazer rollback; se não, investigar o processo com docker stats.",
            "rollback_recommended": False,
            "runbook": RUNBOOKS["moodle"],
        }

    return {
        "severity": "P3",
        "probable_cause": "Alarme sem regra específica",
        "evidence": evidence,
        "immediate_action": "Seguir o runbook geral e escalar se não houver diagnóstico em 15 min.",
        "rollback_recommended": False,
        "runbook": RUNBOOKS["moodle"],
    }


# -----------------------------------------------------------------------------
# Bedrock
# -----------------------------------------------------------------------------
def build_prompt(alarm, datapoints):
    return PROMPT_TEMPLATE.format(
        datapoints=[round(v, 2) for v in datapoints] or "sem dados",
        runbooks=list(RUNBOOKS.values()),
        **{k: v for k, v in alarm.items()},
    )


def normalize_ai_answer(text):
    """Extrai e valida o JSON devolvido pelo modelo. Lança ValueError se inválido."""
    start, end = text.find("{"), text.rfind("}")
    if start == -1 or end == -1:
        raise ValueError("resposta sem JSON")
    data = json.loads(text[start : end + 1])
    required = {"severity", "probable_cause", "immediate_action", "rollback_recommended", "runbook"}
    missing = required - data.keys()
    if missing:
        raise ValueError(f"faltando chaves: {sorted(missing)}")
    if data["severity"] not in SEVERITY_ORDER:
        raise ValueError(f"severidade inválida: {data['severity']}")
    if data["runbook"] not in RUNBOOKS.values():
        data["runbook"] = RUNBOOKS["moodle"]
    data.setdefault("evidence", [])
    data["rollback_recommended"] = bool(data["rollback_recommended"])
    return data


def bedrock_analysis(alarm, datapoints, client):
    response = client.converse(
        modelId=os.environ.get("BEDROCK_MODEL_ID", "amazon.nova-micro-v1:0"),
        messages=[{"role": "user", "content": [{"text": build_prompt(alarm, datapoints)}]}],
        inferenceConfig={"maxTokens": 500, "temperature": 0.2},
    )
    text = response["output"]["message"]["content"][0]["text"]
    return normalize_ai_answer(text)


# -----------------------------------------------------------------------------
# CloudWatch
# -----------------------------------------------------------------------------
def fetch_datapoints(alarm, cloudwatch, minutes=60):
    if alarm["metric_name"] == "desconhecida":
        return []
    now = datetime.now(timezone.utc)
    stats = cloudwatch.get_metric_statistics(
        Namespace=alarm["namespace"],
        MetricName=alarm["metric_name"],
        Dimensions=alarm["dimensions"],
        StartTime=now - timedelta(minutes=minutes),
        EndTime=now,
        Period=300,
        Statistics=["Average"],
    )
    points = sorted(stats.get("Datapoints", []), key=lambda p: p["Timestamp"])
    return [p["Average"] for p in points]


def analyze(event, cloudwatch=None, bedrock=None, use_bedrock=True):
    alarm = parse_alarm(event)
    try:
        datapoints = fetch_datapoints(alarm, cloudwatch) if cloudwatch else []
    except Exception as exc:  # noqa: BLE001 — métrica indisponível não pode derrubar a análise
        print(json.dumps({"warning": "falha ao buscar métricas", "error": str(exc)}))
        datapoints = []

    analysis, source, error = None, "rules", None
    if use_bedrock and bedrock is not None:
        try:
            analysis, source = bedrock_analysis(alarm, datapoints, bedrock), "bedrock"
        except Exception as exc:  # noqa: BLE001 — qualquer erro do Bedrock cai no fallback
            error = f"{type(exc).__name__}: {exc}"
    if analysis is None:
        analysis = rule_based_analysis(alarm, datapoints)

    analysis["source"] = source
    analysis["runbook_url"] = f"{RUNBOOK_BASE_URL}/{analysis['runbook']}"
    result = {"alarm": alarm["alarm_name"], "state": alarm["new_state"], "analysis": analysis}
    if error:
        result["bedrock_error"] = error
    return result


def lambda_handler(event, context):  # pragma: no cover — integração AWS
    import boto3

    use_bedrock = os.environ.get("ENABLE_BEDROCK", "true").lower() == "true"
    result = analyze(
        event,
        cloudwatch=boto3.client("cloudwatch"),
        bedrock=boto3.client("bedrock-runtime") if use_bedrock else None,
        use_bedrock=use_bedrock,
    )
    print(json.dumps(result, ensure_ascii=False))
    return result
