#!/bin/bash
# =============================================================================
# sync-wwwroot.sh — corrige o wwwroot do Moodle quando o IP público da EC2 muda
#
# Problema (incidente real, Aula 12): o Learner Lab desliga a EC2 ao fim da
# sessão e, ao religar, ela ganha outro IP público. O Moodle continua com o
# wwwroot antigo (MOODLE_URL no .env) e redireciona todo acesso para um IP
# que não existe mais: o site fica fora do ar para todos.
#
# Este script roda NA EC2: lê o IP atual pelo IMDSv2, compara com o MOODLE_URL
# e, se mudou, atualiza o .env e recria o contêiner. Instalado como serviço
# systemd (moodle-sync-wwwroot.service), roda sozinho a cada boot.
#
# Uso: sudo ./sync-wwwroot.sh [--dir /opt/moodle] [--dry-run]
# =============================================================================
set -euo pipefail

DIR="/opt/moodle"
DRY_RUN=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) DIR="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    *) echo "Opção desconhecida: $1" >&2; exit 1 ;;
  esac
done

ENV_FILE="$DIR/.env"
LOG="$DIR/.deploy/history.log"
mkdir -p "$DIR/.deploy"
log() { echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $*" | tee -a "$LOG"; }

# IMDSv2: pede um token e depois o IP público da instância
TOKEN=$(curl -s --max-time 5 -X PUT http://169.254.169.254/latest/api/token \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
PUBLIC_IP=$(curl -s --max-time 5 -H "X-aws-ec2-metadata-token: $TOKEN" \
  http://169.254.169.254/latest/meta-data/public-ipv4)
[[ "$PUBLIC_IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || { log "WWWROOT: não consegui ler o IP público (IMDS)"; exit 1; }

WANTED="http://${PUBLIC_IP}"
CURRENT=$(grep -E '^MOODLE_URL=' "$ENV_FILE" | cut -d= -f2- || true)

if [[ "$CURRENT" == "$WANTED" ]]; then
  echo "wwwroot já correto: $CURRENT"
  exit 0
fi

log "WWWROOT: $CURRENT -> $WANTED"
$DRY_RUN && exit 0

if grep -qE '^MOODLE_URL=' "$ENV_FILE"; then
  sed -i "s#^MOODLE_URL=.*#MOODLE_URL=${WANTED}#" "$ENV_FILE"
else
  echo "MOODLE_URL=${WANTED}" >> "$ENV_FILE"
fi

# Recria o contêiner para o entrypoint gerar o config.php com o novo wwwroot
docker compose -f "$DIR/docker-compose.yml" up -d --force-recreate
log "WWWROOT: contêiner recriado com $WANTED"

# Integração com o moodle-notifier (Aula 13), se configurado
if [[ -n "${NOTIFY_URL:-}" ]]; then
  curl -s -o /dev/null --max-time 3 -X POST "${NOTIFY_URL%/}/events" \
    -H 'Content-Type: application/json' -H "X-Notifier-Token: ${NOTIFIER_TOKEN:-}" \
    -d "{\"type\":\"WWWROOT_CHANGED\",\"source\":\"sync-wwwroot.sh\",\"severity\":\"P2\",\"message\":\"wwwroot corrigido para $WANTED\",\"metadata\":{\"from\":\"$CURRENT\",\"to\":\"$WANTED\"}}" || true
fi
