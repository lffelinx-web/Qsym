#!/usr/bin/env bash
# Con el emulador en marcha, comprueba que firebase/firestore.rules compila.
# Una lectura sin sesión debe devolver PERMISSION_DENIED (reglas cargadas), nunca
# «Error compiling rules».
set -euo pipefail
host="${QSYM_EMULATOR_HOST:-127.0.0.1}"
url="http://${host}:8080/v1/projects/demo-qsym/databases/(default)/documents/_qsym_probe/ping"
body=$(curl -sS -m 15 "$url" || true)
if grep -q "Error compiling rules" <<<"$body"; then
  echo "::error::firebase/firestore.rules no compila en el emulador:"
  echo "$body"
  exit 1
fi
if ! grep -q "PERMISSION_DENIED" <<<"$body"; then
  echo "::error::Respuesta inesperada del emulador de Firestore:"; echo "$body"; exit 1
fi
echo "Reglas compiladas y aplicadas por el emulador (lectura sin sesión → PERMISSION_DENIED)."
