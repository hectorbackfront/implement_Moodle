#!/bin/bash
# =============================================================================
# deploy.sh — Deploy do Moodle com rollback automático (Aula 12)
#
# Troca a imagem do serviço no docker-compose.yml, sobe a versão nova e roda
# o health check. Se a versão nova não ficar saudável dentro do prazo, volta
# sozinho para a imagem anterior (estratégia Recreate + auto-rollback) e mede
# o tempo de recuperação (MTTR).
#
# Uso:
#   ./deploy.sh --image <imagem:tag> [--dir /opt/moodle] [--service moodle]
#               [--url http://localhost] [--expect Moodle] [--timeout 300]
#   ./deploy.sh --rollback [--dir /opt/moodle]     # volta para a última versão boa
#
# Arquivos de estado (dentro de --dir):
#   .deploy/last_good_image   imagem que passou no último health check
#   .deploy/history.log       histórico de deploys e rollbacks
#
# Integração (Aula 13): se NOTIFY_URL estiver definida (ex.: http://localhost:3001),
# cada etapa vira um evento no microserviço moodle-notifier (POST /events).
# NOTIFIER_TOKEN, se definido, vai no header X-Notifier-Token.
#
# Códigos de saída: 0 = deploy ok | 1 = falhou e o rollback restaurou o serviço
#                   2 = falhou e o rollback também falhou (escalar: RB-03)
# =============================================================================
set -euo pipefail

DIR="/opt/moodle"
SERVICE="moodle"
URL="http://localhost"
EXPECT="Moodle"
TIMEOUT=300
INTERVAL=5
IMAGE=""
MODE="deploy"

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --image)    IMAGE="$2"; shift 2 ;;
    --dir)      DIR="$2"; shift 2 ;;
    --service)  SERVICE="$2"; shift 2 ;;
    --url)      URL="$2"; shift 2 ;;
    --expect)   EXPECT="$2"; shift 2 ;;
    --timeout)  TIMEOUT="$2"; shift 2 ;;
    --interval) INTERVAL="$2"; shift 2 ;;
    --rollback) MODE="rollback"; shift ;;
    -h|--help)  usage 0 ;;
    *) echo "Opção desconhecida: $1" >&2; usage 1 ;;
  esac
done

COMPOSE_FILE="$DIR/docker-compose.yml"
STATE_DIR="$DIR/.deploy"
HISTORY="$STATE_DIR/history.log"
LAST_GOOD="$STATE_DIR/last_good_image"

[[ -f "$COMPOSE_FILE" ]] || { echo "docker-compose.yml não encontrado em $DIR" >&2; exit 2; }
mkdir -p "$STATE_DIR"

ts()  { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { echo "[$(ts)] $*" | tee -a "$HISTORY"; }
compose() { docker compose -f "$COMPOSE_FILE" "$@"; }

# Envia um evento ao moodle-notifier. Nunca derruba o deploy: se o notifier
# estiver fora, só registra o aviso no histórico.
notify() {
  local type="$1" severity="$2" message="$3" metadata="${4:-}"
  [[ -n "$metadata" ]] || metadata='{}'
  [[ -n "${NOTIFY_URL:-}" ]] || return 0
  local payload
  payload=$(printf '{"type":"%s","source":"deploy.sh","severity":"%s","message":"%s","metadata":%s}' \
    "$type" "$severity" "$message" "$metadata")
  curl -sf -o /dev/null --max-time 3 -X POST "${NOTIFY_URL%/}/events" \
    -H 'Content-Type: application/json' -H "X-Notifier-Token: ${NOTIFIER_TOKEN:-}" \
    -d "$payload" || echo "[$(ts)] aviso: notifier indisponível em $NOTIFY_URL" >> "$HISTORY"
}

# Lê a imagem atual do serviço (primeira linha "image:" dentro do bloco do serviço)
current_image() {
  awk -v svc="  ${SERVICE}:" '
    $0 == svc            { inside = 1; next }
    inside && /^  [^ ]/  { inside = 0 }
    inside && $1 == "image:" { print $2; exit }
  ' "$COMPOSE_FILE"
}

set_image() {
  local new="$1" tmp
  tmp=$(mktemp)
  awk -v svc="  ${SERVICE}:" -v img="$new" '
    $0 == svc            { inside = 1; print; next }
    inside && /^  [^ ]/  { inside = 0 }
    inside && $1 == "image:" && !done { sub(/image:.*/, "image: " img); done = 1 }
    { print }
  ' "$COMPOSE_FILE" > "$tmp"
  cat "$tmp" > "$COMPOSE_FILE" && rm -f "$tmp"
}

# Imagem do contêiner que está de fato rodando (não a que está no arquivo)
running_image() { compose ps --format '{{.Image}}' "$SERVICE" 2>/dev/null | head -1; }

# Health check: o contêiner rodando é a imagem esperada + HTTP 200 + texto
# esperado no corpo, até TIMEOUT segundos. Conferir a imagem evita um falso
# positivo: se o pull da versão nova falha, o compose mantém o contêiner
# antigo de pé e o HTTP continuaria respondendo 200.
wait_healthy() {
  local expected="$1" deadline=$(( $(date +%s) + TIMEOUT )) code body running
  running=$(running_image)
  if [[ "$running" != "$expected" ]]; then
    echo "  ✗ rodando '${running:-nada}', esperado '$expected'"
    return 1
  fi
  while (( $(date +%s) < deadline )); do
    code=$(curl -s -L -o /tmp/deploy_body.$$ -w '%{http_code}' --max-time 10 "$URL" || true)
    body=$(cat /tmp/deploy_body.$$ 2>/dev/null || true)
    if [[ "$code" == "200" ]] && grep -qi -- "$EXPECT" <<<"$body"; then
      rm -f /tmp/deploy_body.$$
      return 0
    fi
    echo "  … aguardando ${URL} (HTTP ${code:-000})"
    sleep "$INTERVAL"
  done
  rm -f /tmp/deploy_body.$$
  return 1
}

switch_to() {
  local img="$1"
  set_image "$img"
  compose pull "$SERVICE" >/dev/null 2>&1 || log "aviso: pull de $img falhou, tentando imagem local"
  # Sem "|| ..." o set -e mataria o script aqui (imagem inexistente, por
  # exemplo) antes de chegar no rollback. O health check decide o resultado.
  compose up -d "$SERVICE" || log "aviso: docker compose up falhou para $img"
}

rollback_to() {
  local img="$1" started="$2"
  log "ROLLBACK iniciado -> $img"
  switch_to "$img"
  if wait_healthy "$img"; then
    local mttr=$(( $(date +%s) - started ))
    log "ROLLBACK OK: serviço restaurado em $img | MTTR=${mttr}s"
    notify ROLLBACK_OK P2 "servico restaurado em $img" "{\"image\":\"$img\",\"mttrSeconds\":$mttr}"
    return 0
  fi
  log "ROLLBACK FALHOU: $img também não respondeu. Escalar (docs/runbooks/RB-03-deploy-com-falha.md)"
  notify ROLLBACK_FAILED P1 "rollback para $img falhou, Moodle fora do ar" "{\"image\":\"$img\"}"
  return 1
}

# -----------------------------------------------------------------------------
if [[ "$MODE" == "rollback" ]]; then
  [[ -s "$LAST_GOOD" ]] || { echo "Sem versão boa registrada em $LAST_GOOD" >&2; exit 2; }
  rollback_to "$(cat "$LAST_GOOD")" "$(date +%s)" && exit 0 || exit 2
fi

[[ -n "$IMAGE" ]] || { echo "Informe --image <imagem:tag>" >&2; usage 1; }

PREVIOUS=$(current_image)
[[ -n "$PREVIOUS" ]] || { echo "Serviço '$SERVICE' sem 'image:' em $COMPOSE_FILE" >&2; exit 2; }
# Se ainda não há versão boa registrada, a atual é a referência de rollback
[[ -s "$LAST_GOOD" ]] || echo "$PREVIOUS" > "$LAST_GOOD"
ROLLBACK_TARGET=$(cat "$LAST_GOOD")

log "DEPLOY iniciado: $PREVIOUS -> $IMAGE (rollback para: $ROLLBACK_TARGET)"
notify DEPLOY_STARTED INFO "deploy de $IMAGE iniciado" "{\"from\":\"$PREVIOUS\",\"to\":\"$IMAGE\"}"
switch_to "$IMAGE"

if wait_healthy "$IMAGE"; then
  echo "$IMAGE" > "$LAST_GOOD"
  log "DEPLOY OK: $IMAGE saudável em $URL"
  notify DEPLOY_OK INFO "$IMAGE saudavel" "{\"image\":\"$IMAGE\"}"
  exit 0
fi

FAILED_AT=$(date +%s)
log "DEPLOY FALHOU: $IMAGE não ficou saudável (imagem rodando: $(running_image))"
notify DEPLOY_FAILED P2 "$IMAGE nao passou no health check" "{\"image\":\"$IMAGE\"}"
compose logs --tail=20 "$SERVICE" 2>&1 | sed 's/^/    /' | tee -a "$HISTORY" || true
rollback_to "$ROLLBACK_TARGET" "$FAILED_AT" && exit 1 || exit 2
