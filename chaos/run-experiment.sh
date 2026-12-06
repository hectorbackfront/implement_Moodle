#!/bin/bash
# =============================================================================
# run-experiment.sh — executa um experimento de Chaos Engineering e mede o RTO
#
# 1. confere o estado estável (a sonda precisa passar antes de quebrar algo)
# 2. injeta a falha
# 3. roda a sonda a cada segundo e anota: primeira falha, recuperação
# 4. compara o RTO medido com a hipótese e grava o resultado em markdown
#
# Uso:
#   chaos/run-experiment.sh --name "E1 ..." --hypothesis-rto 30 \
#       --probe '<comando que sai 0 quando está saudável>' \
#       --inject '<comando que causa a falha>' [--label 'descrição da falha']
#       [--max-wait 600] [--out arquivo.md]
#
# A sonda deve ser o ponto de vista do usuário sempre que possível (ex.: a
# página de login pública do Moodle), não o status do contêiner.
# =============================================================================
set -uo pipefail

NAME="" PROBE="" INJECT="" LABEL="" HYPOTHESIS=60 MAX_WAIT=600 OUT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) NAME="$2"; shift 2 ;;
    --probe) PROBE="$2"; shift 2 ;;
    --inject) INJECT="$2"; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --hypothesis-rto) HYPOTHESIS="$2"; shift 2 ;;
    --max-wait) MAX_WAIT="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) echo "Opção desconhecida: $1" >&2; exit 2 ;;
  esac
done
[[ -n "$NAME" && -n "$PROBE" && -n "$INJECT" ]] || { echo "Informe --name, --probe e --inject" >&2; exit 2; }

now() { date +%s; }
hms() { date -d "@$1" +%H:%M:%S; }
probe() { timeout 10 bash -c "$PROBE" >/dev/null 2>&1; }

echo "== $NAME"
echo "   hipótese: recupera sozinho em até ${HYPOTHESIS}s"

# 1) estado estável
if ! probe; then
  echo "   ABORTADO: o sistema já não está saudável antes do experimento"
  exit 2
fi
echo "   estado estável ok"

# 2) injeção
T_INJECT=$(now)
echo "   [$(hms "$T_INJECT")] injetando falha: ${LABEL:-$INJECT}"
bash -c "$INJECT" >/dev/null 2>&1 || echo "   (comando de injeção saiu com erro, seguindo com a observação)"

# 3) observação
# Recuperação só conta com STABLE sucessos seguidos: no primeiro Game Day o
# Moodle "piscou" durante o reboot do RDS e um 200 isolado parecia recuperação.
STABLE=3
T_FAIL="" T_RECOVER="" SAMPLES=0 FAILED_SAMPLES=0 STREAK=0 T_STREAK=""
while (( $(now) - T_INJECT < MAX_WAIT )); do
  SAMPLES=$((SAMPLES + 1))
  if probe; then
    if [[ -n "$T_FAIL" ]]; then
      STREAK=$((STREAK + 1))
      [[ -n "$T_STREAK" ]] || T_STREAK=$(now)
      if (( STREAK >= STABLE )); then T_RECOVER=$T_STREAK; break; fi
    elif (( $(now) - T_INJECT >= 15 )); then
      break  # a falha nunca apareceu em 15 s: o sistema absorveu o impacto
    fi
  else
    FAILED_SAMPLES=$((FAILED_SAMPLES + 1))
    STREAK=0 T_STREAK=""
    if [[ -z "$T_FAIL" ]]; then
      T_FAIL=$(now)
      echo "   [$(hms "$T_FAIL")] primeira falha observada"
    fi
  fi
  sleep 1
done

# 4) resultado
if [[ -z "$T_FAIL" ]]; then
  RESULT="sem impacto visível (a sonda nunca falhou)"
  RTO=0
  VERDICT="Sim"
elif [[ -z "$T_RECOVER" ]]; then
  RESULT="NÃO recuperou em ${MAX_WAIT}s"
  RTO="> ${MAX_WAIT}"
  VERDICT="Não"
else
  RTO=$((T_RECOVER - T_INJECT))
  RESULT="recuperou às $(hms "$T_RECOVER")"
  if (( RTO <= HYPOTHESIS )); then VERDICT="Sim"; else VERDICT="Não"; fi
fi
echo "   resultado: $RESULT | RTO=${RTO}s | hipótese validada: $VERDICT"

fmt() { if [[ -n "$1" ]]; then hms "$1"; else echo "$2"; fi; }
if [[ -n "$OUT" ]]; then
  {
    echo "### $NAME"
    echo
    echo "| Métrica | Valor |"
    echo "|---|---|"
    echo "| Falha injetada | ${LABEL:-\`$INJECT\`} |"
    echo "| Hora da falha | $(hms "$T_INJECT") |"
    echo "| Primeira falha observada | $(fmt "$T_FAIL" nenhuma) |"
    echo "| Hora da recuperação | $(fmt "$T_RECOVER" -) |"
    echo "| RTO medido | ${RTO} s |"
    echo "| Hipótese (RTO ≤ ${HYPOTHESIS} s) validada? | $VERDICT |"
    echo "| Amostras com falha | ${FAILED_SAMPLES} de ${SAMPLES} |"
    echo
  } >> "$OUT"
fi

[[ "$VERDICT" == "Sim" ]]
