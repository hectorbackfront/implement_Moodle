#!/bin/bash
# =============================================================================
# test-rollback-local.sh — prova o rollback automático do deploy.sh localmente
#
# Sobe um "Moodle de mentira" (nginx servindo uma página com a palavra Moodle),
# faz um deploy de uma versão boa, depois de uma versão quebrada (httpd, que
# não serve a página do Moodle) e confere que o deploy.sh voltou sozinho para
# a versão boa. Leva menos de 1 minuto e não precisa de AWS.
#
# Uso: ./scripts/test-rollback-local.sh
# =============================================================================
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$ROOT/.tmp"
WORK=$(mktemp -d "$ROOT/.tmp/rollback.XXXX")  # dentro do projeto: o Docker Desktop não monta /tmp
PORT="${PORT:-18080}"
PROJECT="moodle-rollback-test"
trap 'docker compose -p "$PROJECT" -f "$WORK/docker-compose.yml" down -v >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT

mkdir -p "$WORK/html"
echo '<html><body><h1>Moodle (simulado)</h1></body></html>' > "$WORK/html/index.html"

cat > "$WORK/docker-compose.yml" <<EOF
name: ${PROJECT}
services:
  moodle:
    image: nginx:1.27-alpine
    ports:
      - "${PORT}:80"
    volumes:
      - ./html:/usr/share/nginx/html:ro
    restart: unless-stopped
EOF

DEPLOY=("$ROOT/scripts/deploy.sh" --dir "$WORK" --url "http://localhost:${PORT}" --timeout 20 --interval 2)

echo "== 1) versão inicial (v1 = nginx:1.27-alpine)"
docker compose -f "$WORK/docker-compose.yml" up -d >/dev/null

echo "== 2) deploy de uma versão boa (v2 = nginx:1.28-alpine)"
"${DEPLOY[@]}" --image nginx:1.28-alpine
echo "   resultado: exit 0 (deploy aceito)"

echo "== 3) deploy de uma versão quebrada (v3 = httpd:2.4-alpine, não serve o Moodle)"
set +e
"${DEPLOY[@]}" --image httpd:2.4-alpine
rc=$?
set -e

running=$(docker compose -f "$WORK/docker-compose.yml" ps --format '{{.Image}}' moodle)
echo "== resultado: exit ${rc}, imagem rodando agora: ${running}"
[[ "$rc" == "1" && "$running" == "nginx:1.28-alpine" ]] || { echo "FALHOU: esperado exit 1 e nginx:1.28-alpine rodando" >&2; exit 1; }
echo "PASSOU (cenário 3): versão quebrada revertida automaticamente"

echo "== 4) deploy de uma tag que não existe (nginx:9.9-nao-existe)"
set +e
"${DEPLOY[@]}" --image nginx:9.9-nao-existe
rc=$?
set -e
running=$(docker compose -f "$WORK/docker-compose.yml" ps --format '{{.Image}}' moodle)
echo "== resultado: exit ${rc}, imagem rodando agora: ${running}"
[[ "$rc" == "1" && "$running" == "nginx:1.28-alpine" ]] || { echo "FALHOU: esperado exit 1 e nginx:1.28-alpine rodando" >&2; exit 1; }
echo "PASSOU (cenário 4): tag inexistente detectada, sem falso 'DEPLOY OK'"

echo "== histórico final:"
grep -E 'DEPLOY|ROLLBACK' "$WORK/.deploy/history.log"
