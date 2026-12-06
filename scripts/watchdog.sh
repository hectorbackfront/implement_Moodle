#!/bin/bash
# =============================================================================
# watchdog.sh — religa serviços parados (achado do Game Day, Aula 14, E2)
#
# O restart policy do Docker ("restart: always") reinicia o contêiner quando o
# processo morre sozinho, mas NÃO quando alguém o derruba com docker kill /
# docker stop: o Docker trata isso como parada manual. No Game Day o notifier
# ficou fora indefinidamente depois de um docker kill (E2).
#
# Este script roda a cada 30 s (moodle-watchdog.timer) e faz "docker compose
# up -d" em cada stack com contêiner parado, o que só sobe o que estiver
# parado (não recria nada). Para parar um serviço de propósito, crie
# <dir>/.maintenance antes.
#
# Uso: watchdog.sh /opt/moodle /opt/notifier
# =============================================================================
set -uo pipefail

for dir in "$@"; do
  compose_file="$dir/docker-compose.yml"
  [[ -f "$compose_file" ]] || continue
  if [[ -f "$dir/.maintenance" ]]; then
    echo "watchdog: $dir em manutenção, ignorado"
    continue
  fi
  stopped=$(docker compose -f "$compose_file" ps -a --status exited --status dead --format '{{.Service}}' 2>/dev/null | tr '\n' ' ')
  if [[ -n "${stopped// /}" ]]; then
    mkdir -p "$dir/.deploy"
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] WATCHDOG: religando ${stopped% } em $dir" | tee -a "$dir/.deploy/history.log"
    docker compose -f "$compose_file" up -d >/dev/null 2>&1
  fi
done
