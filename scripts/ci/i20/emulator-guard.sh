#!/usr/bin/env bash
# I-20 · Aislamiento del emulador entre repeticiones (K3-011).
#
#   emulator-guard.sh ports-free   Antes de arrancar: ningún proceso escucha en los puertos del emulador
#                                  (Auth 9099, Firestore 8080 y 9150, hub 4400, registro 4500).
#   emulator-guard.sh empty        Dentro de emulators:exec, antes de las pruebas: el emulador recién
#                                  arrancado no tiene cuentas de Auth ni documentos en las colecciones
#                                  raíz que usan las pruebas. Solo proyecto demo-qsym en 127.0.0.1.
# Salida: 0 conforme · 1 no conforme (la repetición no es válida) · 2 uso incorrecto.
# No imprime identificadores: solo recuentos. Compatible con bash 3.2 (macOS) y Linux.
set -uo pipefail
project=demo-qsym
host=127.0.0.1

case "${1:-}" in
  ports-free)
    busy=0
    for port in 9099 8080 9150 4400 4500; do
      if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
        echo "emulator-guard: puerto ${port} ocupado antes de arrancar (aislamiento no garantizado)"
        busy=1
      fi
    done
    [[ $busy -eq 0 ]] && echo "emulator-guard: puertos libres"
    exit "$busy"
    ;;
  empty)
    ok=0
    tmp="$(mktemp)"
    # Auth: listado administrativo del emulador (Bearer owner solo existe en el emulador).
    code=$(curl -sS -m 10 -o "$tmp" -w '%{http_code}' -H 'Authorization: Bearer owner' \
      "http://${host}:9099/identitytoolkit.googleapis.com/v1/projects/${project}/accounts:batchGet?maxResults=1" 2>/dev/null || echo 000)
    if [[ "$code" == 200 ]] && n=$(jq -er '(.users // []) | length' "$tmp" 2>/dev/null); then
      echo "emulator-guard: cuentas de Auth=${n}"
      [[ "$n" == 0 ]] || ok=1
    else
      echo "emulator-guard: no se pudo leer Auth (HTTP ${code})"; ok=1
    fi
    for collection in accounts usernames profiles conversations; do
      code=$(curl -sS -m 10 -o "$tmp" -w '%{http_code}' -H 'Authorization: Bearer owner' \
        "http://${host}:8080/v1/projects/${project}/databases/(default)/documents/${collection}?pageSize=1" 2>/dev/null || echo 000)
      if [[ "$code" == 200 ]] && n=$(jq -er '(.documents // []) | length' "$tmp" 2>/dev/null); then
        echo "emulator-guard: documentos en ${collection}=${n}"
        [[ "$n" == 0 ]] || ok=1
      else
        echo "emulator-guard: no se pudo leer ${collection} (HTTP ${code})"; ok=1
      fi
    done
    rm -f "$tmp"
    [[ $ok -eq 0 ]] && echo "emulator-guard: emulador vacío"
    exit "$ok"
    ;;
  *)
    echo "uso: emulator-guard.sh ports-free|empty" >&2; exit 2 ;;
esac
