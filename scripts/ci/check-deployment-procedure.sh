#!/usr/bin/env bash
# Ensaya en Firebase Emulator Suite (demo-qsym) el procedimiento de despliegue y reversión
# de docs/DEPLOYMENT-RULES-PLAN.md, con los mismos archivos y el mismo script de humo:
#   1. firebase.json           → reglas de identidad → smoke-test --expect identity
#   2. firebase.deny-all.json  → denegación total    → smoke-test --expect deny-all
# Nunca contacta el proyecto remoto.
set -euo pipefail
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
mkdir -p build/ci

hash() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }
[[ "$(hash firebase/firestore.rules)" == "$(tr -d '[:space:]' < firebase/firestore.rules.sha256)" ]] \
  || { echo "::error::firestore.rules no coincide con su huella."; exit 1; }
[[ "$(hash firebase/firestore.rules.deny-all)" == "$(tr -d '[:space:]' < firebase/firestore.rules.deny-all.sha256)" ]] \
  || { echo "::error::firestore.rules.deny-all no coincide con su huella."; exit 1; }
grep -q '"rules": "firebase/firestore.rules.deny-all"' firebase.deny-all.json \
  || { echo "::error::firebase.deny-all.json no apunta a firestore.rules.deny-all."; exit 1; }

# Protecciones del script (sin red: curl trampa, proxy cerrado y destinos .invalid).
scripts/remote/testing/test-smoke-guards.sh | tee build/ci/smoke-guards.log
# No basta el código de salida (en bash 3.2 un trap EXIT puede ocultarlo): se exige el resumen.
tail -1 build/ci/smoke-guards.log | grep -qE '^Resultado: [0-9]+ correctas, 0 fallidas$' \
  || { echo "::error::Las protecciones del script de humo no superaron todas las pruebas."; exit 1; }
grep -q '❌' build/ci/smoke-guards.log && { echo "::error::Hay casos fallidos en smoke-guards.log."; exit 1; }

status=0
for step in "firebase.json identity" "firebase.deny-all.json deny-all"; do
  read -r config expect <<<"$step"
  echo "::group::Ensayo con $config (esperado: $expect)"
  npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config "$config" \
    --only auth,firestore --project demo-qsym \
    "scripts/remote/smoke-test.sh --emulator --expect $expect" 2>&1 | tee "build/ci/deployment-rehearsal-$expect.log" || status=1
  echo "::endgroup::"
done
# Comprobación de integridad de solo lectura (docs/F1-CLOSURE-REPORT.md), con datos coherentes y corrompidos.
echo "::group::Ensayo de la comprobación de integridad (emulador)"
npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.json \
  --only auth,firestore --project demo-qsym \
  "scripts/remote/testing/test-integrity-check.sh" 2>&1 | tee build/ci/integrity-rehearsal.log || status=1
grep -q '❌' build/ci/integrity-rehearsal.log && status=1
grep -q '^Resultado: comprobación de integridad ensayada$' build/ci/integrity-rehearsal.log || status=1
echo "::endgroup::"
mv -f firestore-debug.log build/ci/ 2>/dev/null || true
[[ $status -eq 0 ]] && echo "Ensayo de despliegue y reversión superado en el emulador." || echo "::error::Falló el ensayo de despliegue o reversión."
exit $status
