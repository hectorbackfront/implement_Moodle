"""
CLI do DevOps Guardian.

  python -m agent.guardian review  --diff pr.diff            [--out comentario.md]
  python -m agent.guardian drift   --plan plan.json          [--out drift.md] [--fail-on-drift]
  python -m agent.guardian runbook --incident incidente.json [--out RB-xx.md]

Sem --no-bedrock, tenta o Bedrock (boto3, região us-east-1) e cai no modo regras se não conseguir.
Códigos de saída: review sai 1 se o risco for high; drift sai 1 com --fail-on-drift e drift/destruição.
"""

import argparse
import json
import sys
from pathlib import Path

from .agent import DevOpsGuardian, format_drift, format_review


def _bedrock_client(disabled):
    if disabled:
        return None
    try:
        import boto3

        return boto3.client("bedrock-runtime", region_name="us-east-1")
    except Exception:  # noqa: BLE001 — sem boto3/credenciais: modo regras
        return None


def main(argv=None):
    parser = argparse.ArgumentParser(prog="guardian", description="DevOps Guardian do Moodle")
    parser.add_argument("--no-bedrock", action="store_true", help="não tenta o Bedrock (só regras)")
    sub = parser.add_subparsers(dest="command", required=True)
    review = sub.add_parser("review")
    review.add_argument("--diff", required=True)
    drift = sub.add_parser("drift")
    drift.add_argument("--plan", required=True)
    drift.add_argument("--fail-on-drift", action="store_true")
    runbook = sub.add_parser("runbook")
    runbook.add_argument("--incident", required=True)
    for p in (review, drift, runbook):
        p.add_argument("--out")
    args = parser.parse_args(argv)

    guardian = DevOpsGuardian(bedrock_client=_bedrock_client(args.no_bedrock))
    exit_code = 0

    if args.command == "review":
        diff = Path(args.diff).read_text(encoding="utf-8", errors="replace")
        output = guardian.run("Revise este Pull Request e aponte os riscos.", "analyze_pr", {"diff": diff})
        text = format_review(output)
        if output["mode"] == "rules" and output["result"]["risk"] == "high":
            exit_code = 1
    elif args.command == "drift":
        plan = json.loads(Path(args.plan).read_text(encoding="utf-8"))
        output = guardian.run("Verifique drift e mudanças destrutivas neste plano.", "detect_drift", {"plan": plan})
        text = format_drift(output)
        if args.fail_on_drift and output["mode"] == "rules" and output["result"]["status"] in ("drift_detected", "destructive_changes"):
            exit_code = 1
    else:
        incident = json.loads(Path(args.incident).read_text(encoding="utf-8"))
        output = guardian.run("Gere um runbook para este incidente.", "generate_runbook", {"incident": incident})
        text = output["text"] if output["mode"] == "bedrock" else output["result"]["markdown"]

    if args.out:
        Path(args.out).write_text(text, encoding="utf-8")
    print(text)
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
