#!/usr/bin/env bash
# C4 · Ensayo del despliegue y la reversión de las reglas 001-C en UN emulador con estado
# (dentro de `firebase emulators:exec --config firebase.c0-draft.json`), con el mismo script de humo
# que se usaría en C5. Las reglas se cambian en caliente con la API del emulador, como haría un
# despliegue: los datos creados antes de cada cambio siguen ahí.
#   1. Candidata 001-C (identidad + mensajería)      → smoke --expect messaging
#   2. Reversión a la identidad sola (firestore.rules) → smoke --expect identity (mensajería denegada,
#      también la conversación creada en 1)
#   3. Reversión a la denegación total                → smoke --expect deny-all
#   4. Los datos no se pierden con las reversiones (lectura administrativa DEL EMULADOR)
#   5. Nuevo despliegue de la candidata                → smoke --expect messaging
# Nunca contacta el proyecto remoto.
set -euo pipefail
: "${FIRESTORE_EMULATOR_HOST:?Ejecutar dentro de firebase emulators:exec}"
[[ "$FIRESTORE_EMULATOR_HOST" =~ ^(127\.0\.0\.1|localhost):[0-9]+$ ]] || { echo "Emulador no local." >&2; exit 1; }
command -v jq >/dev/null || { echo "::error::Falta jq."; exit 1; }
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
smoke="$root/scripts/remote/smoke-test.sh"
CANDIDATE="$root/firebase/drafts/001-c/firestore.rules"
IDENTITY="$root/firebase/firestore.rules"
DENY="$root/firebase/firestore.rules.deny-all"
BASE="http://$FIRESTORE_EMULATOR_HOST/v1/projects/demo-qsym/databases/(default)/documents"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check() { if [[ "$3" =~ ^($2)$ ]]; then echo "✅ $1 → $3"; pass=$((pass+1)); else echo "❌ $1 → $3 (esperado $2)"; fail=$((fail+1)); fi; }
deploy() { # archivo de reglas → código HTTP de la API del emulador
  jq -Rs '{rules: {files: [{name: "firestore.rules", content: .}]}}' "$1" \
    | curl -sS -g -o "$WORK/deploy" -w '%{http_code}' -X PUT -H 'Content-Type: application/json' --data-binary @- \
      "http://$FIRESTORE_EMULATOR_HOST/emulator/v1/projects/demo-qsym:securityRules"
}
run_smoke() { # etiqueta, expect, [VAR=valor]
  local label=$1 expect=$2; shift 2
  # ${@+"$@"}: con set -u, bash 3.2 (macOS) trata un "$@" vacío como variable sin definir.
  if env ${@+"$@"} bash "$smoke" --emulator --expect "$expect" >"$WORK/$label.log" 2>&1; then rc=0; else rc=$?; fi
  sed 's/^/   /' "$WORK/$label.log"
  check "Humo «${expect}» ($label)" "0 0" "$rc $(grep -c '❌' "$WORK/$label.log" || true)"
}

echo "── 1. Despliegue de la candidata 001-C"
check "Carga de la candidata" 200 "$(deploy "$CANDIDATE")"
run_smoke candidata messaging
CID=$(sed -nE 's/.*conversación (dm1_[0-9A-HJKMNP-TV-Z]{16}_[0-9A-HJKMNP-TV-Z]{16}) .*/\1/p' "$WORK/candidata.log" | head -1)
NAME=$(sed -nE 's/^Identidad de humo: [0-9A-Z]{16} @(smoke_[a-z0-9]+) .*/\1/p' "$WORK/candidata.log" | head -1)
check "Conversación de humo registrada" "dm1_.+" "${CID:-ninguna}"

echo "── 2. Reversión a las reglas de identidad solas"
check "Carga de las reglas de identidad" 200 "$(deploy "$IDENTITY")"
run_smoke identidad identity QSYM_SMOKE_KNOWN_CONVERSATION="$CID"

echo "── 3. Reversión a la denegación total"
check "Carga de la denegación total" 200 "$(deploy "$DENY")"
run_smoke denegacion deny-all QSYM_SMOKE_KNOWN_USERNAME="$NAME"

echo "── 4. Las reversiones no borran datos"
code=$(curl -sS -g -o "$WORK/conv" -w '%{http_code}' -H 'Authorization: Bearer owner' "$BASE/conversations/$CID")
check "La conversación de humo sigue en la base de datos" 200 "$code"
curl -sS -g -o "$WORK/msgs" -H 'Authorization: Bearer owner' "$BASE/conversations/$CID/messages"
check "Su mensaje sigue en la base de datos" 1 "$(jq '[.documents[]?] | length' "$WORK/msgs")"

echo "── 5. Nuevo despliegue de la candidata"
check "Carga de la candidata" 200 "$(deploy "$CANDIDATE")"
run_smoke redespliegue messaging

echo
echo "Resultado: $pass correctas, $fail fallidas"
[[ $fail -eq 0 ]] && echo "Resultado: ensayo de despliegue y reversión de 001-C superado"
[[ $fail -eq 0 ]]
