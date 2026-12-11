#!/usr/bin/env bash
# I-3 · Investigación de TCPToggleProxy (docs/I3-INVESTIGATION-001-C5.md §5). Solo rama investigation/i3-tcp-proxy.
#   1. Compila una vez para pruebas.
#   2. Con Firebase Emulator Suite (demo-qsym) en marcha:
#      · R1, R1b, R2, R5–R7: TCPToggleProxyTests; R3 y R4 aisladas, una tras otra (servidor de eco local).
#      · 10 repeticiones de NetworkInterruptionTests y 10 de PersistenceIntegrationTests.
# Registra TODAS las ejecuciones (código, duración, fallos y líneas «EVIDENCIA I-3») en
# build/ci/i3/summary.txt, sin descartar ninguna. Nunca contacta proyectos reales.
set -uo pipefail
udid="${1:?UDID requerido}"
phase="$(git log -1 --format=%s)"
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
out=build/ci/i3
mkdir -p "$out"

export TEST_RUNNER_QSYM_INTEGRATION=1
export TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60
export I3_UDID="$udid" I3_OUT="$out"

common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")

echo "== I-3 · fase: $phase · commit: $(git rev-parse --short HEAD)" | tee "$out/summary.txt"
SECONDS=0
xcodebuild build-for-testing "${common[@]}" >"$out/build.log" 2>&1
rc=$?
echo "build-for-testing rc=$rc ${SECONDS}s" | tee -a "$out/summary.txt"
[[ $rc -eq 0 ]] || { tail -40 "$out/build.log"; exit $rc; }

npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
  --only auth,firestore --project demo-qsym "bash scripts/ci/i3-runs.sh" 2>&1 | tee "$out/emulators.log"
mv -f firestore-debug.log "$out/" 2>/dev/null || true

echo "== Resumen" ; cat "$out/summary.txt"
failed=$(grep -c ' rc=[1-9]' "$out/summary.txt" || true)
echo "Ejecuciones con fallo: $failed (ninguna se descarta; ver $out/summary.txt)"
[[ "$failed" -eq 0 ]]
