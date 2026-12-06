#!/usr/bin/env bash
# QSYM-MOCK-TRANSPORT
# Transporte simulado para smoke-test.sh --mock. No abre ninguna conexión de red:
# responde como lo harían las reglas de identidad (o la denegación total con
# QSYM_MOCK_RULES=deny-all). Solo acepta destinos http://qsym-smoke.invalid/.
# Variables: QSYM_MOCK_STATE (directorio de estado, obligatorio), QSYM_MOCK_LOG
# (registro de argumentos), QSYM_MOCK_SLEEP (retardo por petición, para pruebas de interrupción).
set -uo pipefail
out=""; url=""; hdr=""; data=""; method="GET"; args="$*"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -H) [[ "$2" == @* ]] && hdr+="$(cat "${2#@}")"; shift 2 ;;
    -d) data="$2"; shift 2 ;;
    -X) method="$2"; shift 2 ;;
    -w|-m) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
[[ -n "${QSYM_MOCK_LOG:-}" ]] && echo "$args" >>"$QSYM_MOCK_LOG"
[[ "$url" == http://qsym-smoke.invalid/* ]] || { echo "transporte simulado: destino rechazado" >&2; exit 90; }
state="${QSYM_MOCK_STATE:?QSYM_MOCK_STATE requerido}"
[[ -n "${QSYM_MOCK_SLEEP:-}" ]] && sleep "$QSYM_MOCK_SLEEP"

code=403
if [[ "$url" == *accounts:signUp ]]; then
  printf '{\n  "idToken": "MOCK_TOKEN_SECRET",\n  "localId": "mockuid123"\n}' >"$out"; code=200
elif [[ "$hdr" == *MOCK_TOKEN_SECRET* && "${QSYM_MOCK_RULES:-identity}" != deny-all ]]; then
  case "$url" in
    */profiles/0000000000000000) code=404 ;;
    */accounts/mockuid123)
      printf '{"fields":{"qsymId":{"stringValue": "%s"}}}' "$(cat "$state/id" 2>/dev/null)" >"$out"; code=200 ;;
    *:commit)
      if [[ ! -f "$state/registered" ]]; then
        touch "$state/registered"
        grep -oE 'profiles/[0-9A-Z]{16}"' <<<"$data" | head -1 | cut -c10-25 >"$state/id"
        grep -oE 'usernames/smoke_[a-z0-9]+"' <<<"$data" | head -1 | sed 's/^usernames\///; s/"$//' >"$state/name"
        code=200
      fi ;;
    */usernames/*)
      name="${url##*/usernames/}"
      [[ "$method" == GET && -f "$state/name" && "$name" == "$(cat "$state/name")" ]] && code=200 || { [[ "$method" == GET ]] && code=404; } ;;
    */profiles/*) [[ "$method" == GET ]] && code=404 ;;
  esac
fi
printf '%s' "$code"
