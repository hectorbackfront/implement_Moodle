"""
Testes estáticos da Aula 12: o script de deploy com rollback é bash válido,
os runbooks existem e seguem o template, e o módulo de monitoramento tem os
alarmes esperados.
"""

import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent
RUNBOOKS = ROOT / "docs" / "runbooks"
RUNBOOK_SECTIONS = ["## Trigger", "## Severidade", "## Diagnóstico", "## Ação Imediata", "## Verificação", "## Escalação"]


@pytest.mark.parametrize("script", ["deploy.sh", "test-rollback-local.sh"])
def test_scripts_have_valid_bash_syntax(script):
    subprocess.run(["bash", "-n", str(ROOT / "scripts" / script)], check=True)


def test_deploy_script_supports_rollback():
    text = (ROOT / "scripts" / "deploy.sh").read_text(encoding="utf-8")
    assert "--rollback" in text
    assert "last_good_image" in text
    assert "MTTR" in text


@pytest.mark.parametrize(
    "name",
    ["RB-01-moodle-fora-do-ar.md", "RB-02-banco-indisponivel.md", "RB-03-deploy-com-falha.md"],
)
def test_runbook_follows_template(name):
    text = (RUNBOOKS / name).read_text(encoding="utf-8")
    for section in RUNBOOK_SECTIONS:
        assert section in text, f"{name} sem a seção {section}"


def test_lambda_runbooks_exist():
    import importlib.util

    path = ROOT / "terraform" / "modules" / "monitoring" / "lambda" / "aiops_analyzer.py"
    spec = importlib.util.spec_from_file_location("aiops_analyzer", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    for runbook in module.RUNBOOKS.values():
        assert (RUNBOOKS / runbook).exists(), f"Lambda aponta para runbook inexistente: {runbook}"


def test_monitoring_module_has_anomaly_detection_alarm():
    text = (ROOT / "terraform" / "modules" / "monitoring" / "main.tf").read_text(encoding="utf-8")
    assert "ANOMALY_DETECTION_BAND" in text
    assert 'data "aws_iam_role" "lab"' in text, "a Lambda deve usar a LabRole (Learner Lab não cria roles)"
    for alarm in ["StatusCheckFailed", "FreeStorageSpace", "CPUUtilization"]:
        assert alarm in text
