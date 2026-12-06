#!/bin/bash
# =============================================================================
# test-e2e-notifier.sh — teste ponta a ponta da integração (Aula 13)
#
# Fluxo validado:  deploy.sh ──POST /events──► moodle-notifier ──GET /status──► Moodle
#
#   1. sobe um Moodle simulado (nginx) e o moodle-notifier (imagem real)
#   2. deploy de versão boa        -> notifier registra DEPLOY_STARTED + DEPLOY_OK
#   3. deploy de versão quebrada   -> DEPLOY_FAILED + ROLLBACK_OK com o MTTR
#   4. /events/summary             -> change failure rate = 0.5
#   5. derruba o Moodle            -> /status do notifier responde 503
#
# Uso: ./scripts/test-e2e-notifier.sh   (precisa só de Docker; ~1 min)
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$ROOT/.tmp"
WORK=$(mktemp -d "$ROOT/.tmp/e2e.XXXX")
MOODLE_PORT="${MOODLE_PORT:-18081}"
NOTIFIER_PORT="${NOTIFIER_PORT:-13002}"
TOKEN="e2e-$(date +%s)"
PROJECT="moodle-e2e"
COMPOSE=(docker compose -p "$PROJECT" -f "$WORK/docker-compose.yml")
trap '"${COMPOSE[@]}" down -v >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT

FAILS=0
check() {  # check <descrição> <esperado> <obtido>
  if [[ "$2" == "$3" ]]; then echo "  ✓ $1 ($3)"; else echo "  ✗ $1: esperado '$2', obtido '$3'"; FAILS=$((FAILS + 1)); fi
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1], {'d': d}))" "$1"; }

echo "== build da imagem do notifier"
docker build -q -t moodle-notifier:e2e --build-arg APP_VERSION=e2e "$ROOT/services/moodle-notifier" >/dev/null

mkdir -p "$WORK/html"
echo '<html><body><h1>Moodle (simulado)</h1></body></html>' > "$WORK/html/index.html"
cat > "$WORK/docker-compose.yml" <<EOF
name: ${PROJECT}
services:
  moodle:
    image: nginx:1.27-alpine
    ports:
      - "${MOODLE_PORT}:80"
    volumes:
      - ./html:/usr/share/nginx/html:ro
  notifier:
    image: moodle-notifier:e2e
    ports:
      - "${NOTIFIER_PORT}:3001"
    environment:
      - MOODLE_URL=http://moodle/
      - NOTIFIER_TOKEN=${TOKEN}
EOF

echo "== 1) subindo Moodle simulado + notifier"
"${COMPOSE[@]}" up -d >/dev/null 2>&1
for _ in $(seq 1 20); do
  curl -sf "http://localhost:${NOTIFIER_PORT}/health" >/dev/null && break
  sleep 1
done
check "notifier /health" "healthy" "$(curl -s "http://localhost:${NOTIFIER_PORT}/health" | json "d['status']")"
check "notifier enxerga o Moodle (/status)" "True" "$(curl -s "http://localhost:${NOTIFIER_PORT}/status" | json "d['moodle']['up']")"

export NOTIFY_URL="http://localhost:${NOTIFIER_PORT}" NOTIFIER_TOKEN="$TOKEN"
DEPLOY=("$ROOT/scripts/deploy.sh" --dir "$WORK" --url "http://localhost:${MOODLE_PORT}" --timeout 15 --interval 2)

echo "== 2) deploy de versão boa"
"${DEPLOY[@]}" --image nginx:1.28-alpine >/dev/null 2>&1

echo "== 3) deploy de versão quebrada (httpd) -> rollback"
set +e; "${DEPLOY[@]}" --image httpd:2.4-alpine >/dev/null 2>&1; rc=$?; set -e
check "deploy.sh saiu com 1 (falhou e restaurou)" "1" "$rc"

echo "== 4) o notifier recebeu a cadeia de eventos"
SUMMARY=$(curl -s "http://localhost:${NOTIFIER_PORT}/events/summary")
check "DEPLOY_STARTED" "2" "$(json "d['byType']['DEPLOY_STARTED']" <<<"$SUMMARY")"
check "DEPLOY_OK" "1" "$(json "d['byType']['DEPLOY_OK']" <<<"$SUMMARY")"
check "DEPLOY_FAILED" "1" "$(json "d['byType']['DEPLOY_FAILED']" <<<"$SUMMARY")"
check "ROLLBACK_OK" "1" "$(json "d['byType']['ROLLBACK_OK']" <<<"$SUMMARY")"
check "change failure rate" "0.5" "$(json "d['changeFailureRate']" <<<"$SUMMARY")"
echo "  MTTR registrado pelo notifier: $(json "d['meanTimeToRecoverySeconds']" <<<"$SUMMARY")s"
check "POST sem token é recusado" "401" \
  "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$NOTIFY_URL/events" -H 'Content-Type: application/json' -d '{}')"

echo "== 5) Moodle fora do ar -> /status do notifier"
"${COMPOSE[@]}" stop moodle >/dev/null 2>&1
check "/status responde 503" "503" "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${NOTIFIER_PORT}/status")"
check "/health continua 200 (o notifier não cai junto)" "200" "$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${NOTIFIER_PORT}/health")"

echo "== eventos registrados (mais novo primeiro):"
curl -s "http://localhost:${NOTIFIER_PORT}/events" | json "'\n'.join(f\"  #{e['id']} {e['type']:<15} {e['severity']:<4} {e['message']}\" for e in d['events'])"

if (( FAILS > 0 )); then echo "E2E FALHOU: $FAILS verificação(ões)"; exit 1; fi
echo "E2E PASSOU"
