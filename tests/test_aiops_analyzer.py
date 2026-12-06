"""
Testes da Lambda de AIOps (Aula 12): parsing do alarme, análise por regras
e fallback quando o Bedrock falha. Não precisam de AWS: os clientes boto3
são substituídos por dublês.
"""

import importlib.util
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

_PATH = Path(__file__).parent.parent / "terraform" / "modules" / "monitoring" / "lambda" / "aiops_analyzer.py"
_spec = importlib.util.spec_from_file_location("aiops_analyzer", _PATH)
aiops = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(aiops)


def _alarm(metric="CPUUtilization", namespace="AWS/EC2", state="ALARM", name="moodle-ec2-cpu-high"):
    return {
        "AlarmName": name,
        "AlarmDescription": "teste",
        "OldStateValue": "OK",
        "NewStateValue": state,
        "NewStateReason": "Threshold Crossed",
        "Trigger": {
            "MetricName": metric,
            "Namespace": namespace,
            "Dimensions": [{"name": "InstanceId", "value": "i-123"}],
        },
    }


def _sns(alarm):
    return {"Records": [{"Sns": {"Message": json.dumps(alarm)}}]}


class FakeCloudWatch:
    def __init__(self, values):
        self.values = values

    def get_metric_statistics(self, **kwargs):
        now = datetime.now(timezone.utc)
        return {
            "Datapoints": [
                {"Timestamp": now - timedelta(minutes=5 * (len(self.values) - i)), "Average": v}
                for i, v in enumerate(self.values)
            ]
        }


class FakeBedrock:
    def __init__(self, text=None, error=None):
        self.text, self.error, self.calls = text, error, 0

    def converse(self, **kwargs):
        self.calls += 1
        if self.error:
            raise self.error
        return {"output": {"message": {"content": [{"text": self.text}]}}}


def test_parse_alarm_from_sns_envelope():
    parsed = aiops.parse_alarm(_sns(_alarm()))
    assert parsed["alarm_name"] == "moodle-ec2-cpu-high"
    assert parsed["metric_name"] == "CPUUtilization"
    assert parsed["dimensions"] == [{"Name": "InstanceId", "Value": "i-123"}]


def test_parse_anomaly_alarm_uses_metric_query():
    alarm = _alarm(name="moodle-ec2-cpu-anomaly")
    alarm["Trigger"] = {
        "Metrics": [
            {"Id": "band", "Expression": "ANOMALY_DETECTION_BAND(cpu, 2)"},
            {
                "Id": "cpu",
                "MetricStat": {
                    "Metric": {
                        "Namespace": "AWS/EC2",
                        "MetricName": "CPUUtilization",
                        "Dimensions": [{"name": "InstanceId", "value": "i-9"}],
                    }
                },
            },
        ]
    }
    parsed = aiops.parse_alarm(alarm)
    assert parsed["metric_name"] == "CPUUtilization"
    assert parsed["dimensions"][0]["Value"] == "i-9"


@pytest.mark.parametrize(
    "metric,namespace,expected_severity,expected_runbook",
    [
        ("StatusCheckFailed", "AWS/EC2", "P1", "RB-01-moodle-fora-do-ar.md"),
        ("FreeStorageSpace", "AWS/RDS", "P2", "RB-02-banco-indisponivel.md"),
        ("CPUUtilization", "AWS/RDS", "P2", "RB-02-banco-indisponivel.md"),
        ("CPUUtilization", "AWS/EC2", "P3", "RB-01-moodle-fora-do-ar.md"),
    ],
)
def test_rule_based_severity(metric, namespace, expected_severity, expected_runbook):
    alarm = aiops.parse_alarm(_alarm(metric=metric, namespace=namespace))
    result = aiops.rule_based_analysis(alarm, [40, 50, 60])
    assert result["severity"] == expected_severity
    assert result["runbook"] == expected_runbook
    assert result["rollback_recommended"] is False


def test_cpu_above_90_escalates_to_p2():
    alarm = aiops.parse_alarm(_alarm())
    assert aiops.rule_based_analysis(alarm, [50, 70, 95])["severity"] == "P2"


def test_ok_state_is_p4():
    alarm = aiops.parse_alarm(_alarm(state="OK"))
    assert aiops.rule_based_analysis(alarm, [30])["severity"] == "P4"


def test_bedrock_answer_is_used_when_valid():
    answer = json.dumps(
        {
            "severity": "P2",
            "probable_cause": "deploy novo",
            "evidence": ["CPU subiu após deploy"],
            "immediate_action": "rollback",
            "rollback_recommended": True,
            "runbook": "RB-03-deploy-com-falha.md",
        }
    )
    bedrock = FakeBedrock(text="Aqui está:\n" + answer)
    result = aiops.analyze(_sns(_alarm()), FakeCloudWatch([30, 60, 85]), bedrock)
    assert bedrock.calls == 1
    assert result["analysis"]["source"] == "bedrock"
    assert result["analysis"]["rollback_recommended"] is True
    assert result["analysis"]["runbook_url"].endswith("RB-03-deploy-com-falha.md")


def test_falls_back_to_rules_when_bedrock_fails():
    bedrock = FakeBedrock(error=RuntimeError("AccessDeniedException"))
    result = aiops.analyze(_sns(_alarm(metric="StatusCheckFailed")), FakeCloudWatch([1, 1]), bedrock)
    assert result["analysis"]["source"] == "rules"
    assert result["analysis"]["severity"] == "P1"
    assert "AccessDeniedException" in result["bedrock_error"]


def test_falls_back_when_bedrock_returns_invalid_json():
    bedrock = FakeBedrock(text="não sei")
    result = aiops.analyze(_sns(_alarm()), FakeCloudWatch([10]), bedrock)
    assert result["analysis"]["source"] == "rules"


def test_invalid_severity_is_rejected():
    with pytest.raises(ValueError):
        aiops.normalize_ai_answer(
            '{"severity":"P9","probable_cause":"x","immediate_action":"y",'
            '"rollback_recommended":false,"runbook":"RB-01-moodle-fora-do-ar.md"}'
        )
