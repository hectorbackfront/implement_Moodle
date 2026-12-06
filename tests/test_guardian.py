"""
Testes do DevOps Guardian (Aula 14): regras de revisão de PR, detecção de
drift, geração de runbook e o loop de tool use com um Bedrock simulado.
"""

import json

import pytest

from agent.guardian import tools
from agent.guardian.__main__ import main
from agent.guardian.agent import DevOpsGuardian, format_drift, format_review

# Valores no formato real, mas inventados e montados por partes, para o
# próprio Guardian não acusar este arquivo (nunca use segredo real em teste)
FAKE_KEY_ID = "ASIA" + "FAKEKEYFORTESTS0"
FAKE_PEM_HEADER = "-----BEGIN RSA " + "PRIVATE KEY-----"
LATEST_IMAGE = "    image: oksigenia/moodle:" + "latest"


def diff_of(path, added=(), removed=()):
    lines = [f"diff --git a/{path} b/{path}", "index 1..2 100644", f"--- a/{path}", f"+++ b/{path}", "@@ -1 +1 @@"]
    lines += [f"-{line}" for line in removed] + [f"+{line}" for line in added]
    return "\n".join(lines) + "\n"


def rules(result):
    return {f["rule"] for f in result["findings"]}


def test_parse_unified_diff_separates_files_and_lines():
    parsed = tools.parse_unified_diff(diff_of("a.txt", ["novo"], ["velho"]) + diff_of("b.txt", ["x"]))
    assert parsed["a.txt"] == {"added": ["novo"], "removed": ["velho"]}
    assert parsed["b.txt"]["added"] == ["x"]


@pytest.mark.parametrize(
    "diff,rule,risk",
    [
        (diff_of("cfg.sh", [f"export KEY={FAKE_KEY_ID}"]), "SECRET", "high"),
        (diff_of("x.pem", [FAKE_PEM_HEADER]), "SECRET", "high"),
        (diff_of("terraform/terraform.tfstate", ["{}"]), "FORBIDDEN_FILE", "high"),
        (diff_of("docker/.env", ["A=1"]), "FORBIDDEN_FILE", "high"),
        (diff_of("terraform/modules/compute/user_data.sh", ["echo oi"]), "EC2_RESTART", "high"),
        (diff_of("terraform/modules/database/main.tf", ["publicly_accessible = true"]), "PUBLIC_DB", "high"),
        (diff_of("terraform/modules/networking/main.tf", ['cidr_blocks = ["0.0.0.0/0"]']), "OPEN_CIDR", "medium"),
        (diff_of("terraform/modules/database/main.tf", ["skip_final_snapshot = true"]), "DESTRUCTIVE_SETTING", "medium"),
        (diff_of("docker/docker-compose.yml", [LATEST_IMAGE]), "LATEST_TAG", "medium"),
        (diff_of("scripts/deploy.sh", ["echo novo"]), "NO_TESTS", "low"),
    ],
)
def test_analyze_pr_rules(diff, rule, risk):
    result = tools.analyze_pr(diff)
    assert rule in rules(result)
    assert result["risk"] == risk


def test_ignore_marker_skips_content_rules_but_not_forbidden_files():
    marked = diff_of("cfg.sh", [f"KEY={FAKE_KEY_ID}  # guardian:ignore"])
    assert "SECRET" not in rules(tools.analyze_pr(marked))
    forbidden = diff_of("docker/.env", ["A=1  # guardian:ignore"])
    assert "FORBIDDEN_FILE" in rules(tools.analyze_pr(forbidden))


def test_guardian_does_not_flag_its_own_source():
    from pathlib import Path

    root = Path(__file__).parent.parent
    diff = "".join(
        diff_of(str(p.relative_to(root)), p.read_text(encoding="utf-8").splitlines())
        for p in [root / "agent" / "guardian" / "tools.py", Path(__file__)]
    )
    found = {f["rule"] for f in tools.analyze_pr(diff)["findings"] if f["severity"] in ("high", "medium")}
    assert found == set(), f"o Guardian acusou o próprio código: {found}"


def test_placeholder_password_is_not_a_secret():
    result = tools.analyze_pr(diff_of("docker/.env.example", ["MOODLE_PASSWORD=changeme_strong_password"]))
    assert "SECRET" not in rules(result)


def test_code_with_tests_has_no_missing_test_finding():
    result = tools.analyze_pr(diff_of("scripts/deploy.sh", ["x"]) + diff_of("tests/test_deploy.py", ["y"]))
    assert "NO_TESTS" not in rules(result)
    assert result["risk"] == "none"


def test_large_pr_and_pipeline_change():
    diff = diff_of(".github/workflows/x.yml", ["a"] * 600)
    assert {"LARGE_PR", "PIPELINE_CHANGE"} <= rules(tools.analyze_pr(diff))


PLAN_WITH_DRIFT = {
    "resource_drift": [
        {
            "address": "module.compute.aws_instance.this",
            "change": {
                "actions": ["update"],
                "before": {"public_ip": "44.208.21.168", "tags_all": {}},
                "after": {"public_ip": "54.196.14.249", "tags_all": {"a": 1}},
            },
        }
    ],
    "resource_changes": [
        {"address": "module.compute.aws_instance.this", "change": {"actions": ["no-op"]}},
        {"address": "module.x.aws_sns_topic.t", "change": {"actions": ["create"]}},
    ],
}


def test_detect_drift_reports_changed_attributes_ignoring_tags_all():
    result = tools.detect_drift(PLAN_WITH_DRIFT)
    assert result["status"] == "drift_detected"
    assert result["drift"][0]["attributes"] == ["public_ip"]
    assert result["planned"]["create"] == ["module.x.aws_sns_topic.t"]


@pytest.mark.parametrize(
    "actions,status,bucket",
    [
        (["delete", "create"], "destructive_changes", "replace"),
        (["delete"], "destructive_changes", "delete"),
        (["update"], "pending_changes", "update"),
    ],
)
def test_detect_drift_classifies_planned_changes(actions, status, bucket):
    plan = {"resource_changes": [{"address": "aws_db_instance.this", "change": {"actions": actions}}]}
    result = tools.detect_drift(plan)
    assert result["status"] == status
    assert result["planned"][bucket] == ["aws_db_instance.this"]


def test_detect_drift_in_sync():
    assert tools.detect_drift({"resource_changes": []})["status"] == "in_sync"


def test_generate_runbook_has_all_template_sections():
    md = tools.generate_runbook({
        "title": "Reboot do RDS",
        "severity": "P2",
        "triggers": ["alarme X"],
        "diagnosis": [
            {"description": "status do RDS", "command": "aws rds describe-db-instances"},
            {"description": "olhar o Moodle"},
        ],
        "actions": ["esperar"],
        "verification": ["login ok"],
        "escalation": ["dono"],
    })
    for section in ["## Trigger", "## Severidade: P2", "## Diagnóstico", "## Ação Imediata", "## Verificação", "## Escalação"]:
        assert section in md
    assert "aws rds describe-db-instances" in md
    assert "- [ ] login ok" in md


class FakeBedrock:
    """Simula o Converse: primeiro pede a ferramenta, depois responde em texto."""

    def __init__(self, fail=False):
        self.fail, self.calls = fail, []

    def converse(self, **kwargs):
        if self.fail:
            raise RuntimeError("AccessDeniedException")
        self.calls.append(kwargs)
        if len(self.calls) == 1:
            return {
                "stopReason": "tool_use",
                "output": {"message": {"role": "assistant", "content": [
                    {"toolUse": {"toolUseId": "t1", "name": "analyze_pr", "input": {"diff": diff_of("docker/.env", ["A=1"])}}}
                ]}},
            }
        return {
            "stopReason": "end_turn",
            "output": {"message": {"role": "assistant", "content": [{"text": "Risco alto: .env no PR. Bloquear."}]}},
        }


def test_agent_tool_use_loop_with_bedrock():
    fake = FakeBedrock()
    out = DevOpsGuardian(bedrock_client=fake).run("revise", "analyze_pr", {"diff": ""})
    assert out["mode"] == "bedrock"
    assert out["tool_calls"] == ["analyze_pr"]
    blocks = [b for m in fake.calls[1]["messages"] for b in m["content"] if "toolResult" in b]
    tool_result = blocks[0]["toolResult"]["content"][0]["json"]
    assert tool_result["risk"] == "high"
    assert "Bloquear" in format_review(out)


def test_agent_falls_back_to_rules_when_bedrock_denied():
    out = DevOpsGuardian(bedrock_client=FakeBedrock(fail=True)).run("revise", "analyze_pr", {"diff": diff_of("a.py", ["x"])})
    assert out["mode"] == "rules"
    assert "AccessDeniedException" in out["fallback_reason"]
    assert "modo: regras" in format_review(out)


def test_format_drift_rules_mode():
    out = DevOpsGuardian().run("drift", "detect_drift", {"plan": PLAN_WITH_DRIFT})
    md = format_drift(out)
    assert "drift_detected" in md and "public_ip" in md


def test_cli_review_exits_1_on_high_risk(tmp_path, capsys):
    diff = tmp_path / "pr.diff"
    diff.write_text(diff_of("terraform/terraform.tfstate", ["{}"]))
    assert main(["--no-bedrock", "review", "--diff", str(diff)]) == 1
    assert "FORBIDDEN_FILE" in capsys.readouterr().out


def test_cli_drift_and_runbook(tmp_path):
    plan = tmp_path / "plan.json"
    plan.write_text(json.dumps(PLAN_WITH_DRIFT))
    assert main(["--no-bedrock", "drift", "--plan", str(plan), "--fail-on-drift"]) == 1
    incident = tmp_path / "inc.json"
    incident.write_text(json.dumps({"title": "Teste"}))
    out = tmp_path / "rb.md"
    assert main(["--no-bedrock", "runbook", "--incident", str(incident), "--out", str(out)]) == 0
    assert out.read_text().startswith("# Runbook: Teste")
