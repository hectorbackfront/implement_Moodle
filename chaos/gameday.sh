#!/bin/bash
# =============================================================================
# gameday.sh — Game Day do Moodle na AWS (Aula 14)
#
# Roda os experimentos na ordem, contra o ambiente real (EC2 + RDS), e grava
# o relatório em docs/evidencias/aula-14/gameday-<data>.md.
#
#   E1  crash do processo do notifier (kill -9)       hipótese: RTO ≤ 30 s
#   E2  operador derruba o notifier (docker kill)      hipótese: RTO ≤ 30 s
#   E3  crash do processo do Moodle (kill -9)          hipótese: RTO ≤ 90 s
#   E4  notifier fora durante um deploy do Moodle      hipótese: deploy segue (degradação graciosa)
#   E5  reboot do RDS                                  hipótese: RTO ≤ 300 s, sem intervenção
#
# Uso: chaos/gameday.sh <ip-da-ec2> [chave-ssh]
# =============================================================================
set -uo pipefail

HOST="${1:?informe o IP da EC2}"
KEY="${2:-$HOME/.ssh/moodle_key}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/docs/evidencias/aula-14/gameday-$(date +%Y-%m-%d).md"
RUN="$ROOT/chaos/run-experiment.sh"
CTL="$ROOT/.tmp/ssh-gameday"
mkdir -p "$ROOT/.tmp"

# Conexão SSH reaproveitada (ControlMaster): a sonda roda a cada segundo
SSH="ssh -i $KEY -o BatchMode=yes -o LogLevel=ERROR -o ControlMaster=auto -o ControlPath=$CTL -o ControlPersist=900 ec2-user@$HOST"
$SSH true || { echo "sem SSH para $HOST" >&2; exit 2; }

# A sonda exige o formulário de login (name="username"), não só a palavra
# "Moodle": no primeiro Game Day uma página com "Moodle" respondeu 200 com o
# banco ainda fora (falso positivo no E5).
PAGE="$ROOT/.tmp/gameday-page.html"
MOODLE_PROBE="test \"\$(curl -s -o $PAGE -w '%{http_code}' --max-time 5 http://$HOST/login/index.php)\" = 200 && grep -q 'name=\"username\"' $PAGE"
NOTIFIER_PROBE="$SSH 'curl -sf --max-time 3 http://127.0.0.1:3001/health'"

{
  echo "# Game Day — Moodle na AWS ($(date +%d/%m/%Y))"
  echo
  echo "Ambiente: EC2 \`$HOST\` (t3.micro, Moodle \`oksigenia/moodle:4.5\` + \`moodle-notifier\`), RDS PostgreSQL \`moodle-db\`."
  echo "Sondas do ponto de vista do usuário: página de login pública do Moodle (HTTP 200 + formulário de login) e \`/health\` do notifier (via SSH, ele só ouve em 127.0.0.1)."
  echo "Horários no fuso de Brasília (UTC-3); os logs do deploy.sh estão em UTC."
  echo
} > "$OUT"

"$RUN" --out "$OUT" --name "E1 — crash do processo do notifier (kill -9)" --hypothesis-rto 30 \
  --label "\`kill -9\` no PID principal do contêiner do notifier" \
  --probe "$NOTIFIER_PROBE" \
  --inject "$SSH 'sudo kill -9 \$(sudo docker inspect -f {{.State.Pid}} notifier-notifier-1)'"

"$RUN" --out "$OUT" --name "E2 — operador derruba o notifier (docker kill)" --hypothesis-rto 30 --max-wait 60 \
  --label "\`docker kill\` no contêiner do notifier" \
  --probe "$NOTIFIER_PROBE" \
  --inject "$SSH 'sudo docker kill notifier-notifier-1'"
# E2 deixa o notifier parado se a hipótese falhar: religa para seguir o Game Day
$SSH 'sudo docker compose -f /opt/notifier/docker-compose.yml up -d' >/dev/null 2>&1
sleep 5

"$RUN" --out "$OUT" --name "E3 — crash do processo do Moodle (kill -9)" --hypothesis-rto 90 \
  --label "\`kill -9\` no PID principal do contêiner do Moodle" \
  --probe "$MOODLE_PROBE" \
  --inject "$SSH 'sudo kill -9 \$(sudo docker inspect -f {{.State.Pid}} moodle-moodle-1)'"

echo "== E4 — notifier fora durante um deploy do Moodle"
{
  echo "### E4 — notifier fora durante um deploy do Moodle"
  echo
  echo "Hipótese: o deploy do Moodle termina com sucesso mesmo sem o notifier (degradação graciosa)."
  echo
  echo '```'
  $SSH "sudo docker compose -f /opt/notifier/docker-compose.yml stop >/dev/null 2>&1
        sudo NOTIFY_URL=http://127.0.0.1:3001 /opt/moodle/deploy.sh --dir /opt/moodle \
          --url http://$HOST/login/index.php --image oksigenia/moodle:4.5 --timeout 120 --interval 10 2>&1 | grep -E '^\\[|aguardando'
        echo \"exit=\${PIPESTATUS[0]}\"
        tail -3 /opt/moodle/.deploy/history.log | grep -i notifier
        sudo docker compose -f /opt/notifier/docker-compose.yml start >/dev/null 2>&1"
  echo '```'
  echo
} | tee -a "$OUT"

DB_PROBE="$MOODLE_PROBE"
"$RUN" --out "$OUT" --name "E5 — reboot do RDS" --hypothesis-rto 300 --max-wait 900 \
  --label "\`aws rds reboot-db-instance --db-instance-identifier moodle-db\`" \
  --probe "$DB_PROBE" \
  --inject "aws rds reboot-db-instance --region us-east-1 --db-instance-identifier moodle-db"

ssh -o ControlPath="$CTL" -O exit "ec2-user@$HOST" 2>/dev/null
echo "relatório: $OUT"
