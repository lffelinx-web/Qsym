#!/usr/bin/env bash
# Ejecuta las pruebas con Firebase Emulator Suite (Auth + Firestore) en marcha.
# Proyecto demo-qsym: no hay credenciales ni contacto con proyectos reales.
set -euo pipefail

udid="${1:?UDID requerido}"
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
mkdir -p build/ci

java -version 2>&1 | head -1
node --version

# xcodebuild reenvía al proceso de pruebas las variables TEST_RUNNER_* sin el prefijo.
export TEST_RUNNER_QSYM_INTEGRATION=1
export TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
# Arranque en frío de varios clientes simultáneos contra el emulador (ver FirebaseIdentityRepository).
export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60

status=0
npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec \
  --only auth,firestore --project demo-qsym \
  "scripts/ci/check-rules-compile.sh && scripts/ci/xcodebuild.sh test $udid" 2>&1 | tee build/ci/emulators.log || status=$?

mv -f firestore-debug.log build/ci/ 2>/dev/null || true
exit $status
