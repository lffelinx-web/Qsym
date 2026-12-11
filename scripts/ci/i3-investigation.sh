#!/usr/bin/env bash
# I-3 · Investigación (docs/I3-INVESTIGATION-001-C5.md, docs/I3-COMPARATIVE-001-C5.md). Solo rama
# investigation/i3-tcp-proxy. Uso: i3-investigation.sh <udid> <modo>
#   base : R1, R1b, R2, R5–R7; R3 y R4 aisladas; 10 repeticiones de red y 10 de persistencia.
#   r3x  : experimento de concurrencia controlada (original/corregido × 1, 3, 10, 50, 200).
#   i2   : 30 repeticiones aisladas de PersistenceIntegrationTests (trazas de I-2 e I-8).
#   i6   : 30 repeticiones aisladas de QSymInfrastructureTests con la traza de I-6 (sin emulador).
#   r3cmp: R3 frente a R3X corregido-200, 5 + 5 en el mismo equipo, orden alternado.
#   i17s : 30 repeticiones de identitySwitchInSameInstance (I-1), cada una en su proceso.
#   i17c : 30 repeticiones de cacheIsolation (I-7), cada una en su proceso.
#   i17b : 10 repeticiones de todos los objetivos, como la CI normal (I-1/I-7 en la suite completa).
# Cada repetición tiene un límite global (§17.1); al superarlo se guardan diagnósticos y cuenta como fallo.
# Registra TODAS las ejecuciones en build/ci/i3-<modo>/summary.txt, sin descartar ninguna, y la carga
# del equipo cada 5 s en load.txt. Nunca contacta proyectos reales (emulador demo-qsym).
set -uo pipefail
udid="${1:?UDID requerido}"
mode="${2:?modo requerido (base|r3x|r3cmp|i2|i6|i17s|i17c|i17b)}"
phase="$(git log -1 --format=%s)"
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
out="build/ci/i3-${mode}"
mkdir -p "$out"

export TEST_RUNNER_QSYM_INTEGRATION=1
export TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60
export I3_UDID="$udid" I3_OUT="$out" I3_MODE="$mode"
# Presupuesto: 225 min desde aquí (el trabajo tiene 240 y necesita margen para guardar registros).
export I3_DEADLINE=$(( $(date +%s) + 225 * 60 ))

common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")
extra=()
# Cada trabajo experimental compila solo lo suyo (aislados entre sí; la suite normal no contiene nada de esto):
#   base → R3/R4 (QSYM_I3_LOAD_TESTS) · r3x → experimento R3X y proxy original (QSYM_I3_EXPERIMENT)
#   r3cmp → ambos (compara R3 con R3X) · i2, i6, i17s, i17c, i17b → nada (compilación normal).
case "$mode" in
  base) extra=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_LOAD_TESTS') ;;
  r3x)  extra=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_EXPERIMENT') ;;
  r3cmp) extra=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_LOAD_TESTS QSYM_I3_EXPERIMENT') ;;
esac

echo "== I-3 · modo: ${mode} · fase: ${phase} · commit: $(git rev-parse --short HEAD)" | tee "$out/summary.txt"
echo "equipo: $(sysctl -n hw.model) · núcleos: $(sysctl -n hw.ncpu) · macOS $(sw_vers -productVersion)" | tee -a "$out/summary.txt"

# Carga del equipo durante todo el trabajo (hora UTC y loadavg 1/5/15 min).
( while :; do echo "$(date -u +%H:%M:%S) $(sysctl -n vm.loadavg)"; sleep 5; done ) > "$out/load.txt" 2>&1 &
sampler=$!
trap 'kill "$sampler" 2>/dev/null || true' EXIT

SECONDS=0
xcodebuild build-for-testing "${common[@]}" ${extra[@]+"${extra[@]}"} >"$out/build.log" 2>&1
rc=$?
echo "build-for-testing rc=$rc ${SECONDS}s" | tee -a "$out/summary.txt"
[[ $rc -eq 0 ]] || { tail -40 "$out/build.log"; exit $rc; }

# Opción A: comprobación explícita de lo compilado en el paquete de pruebas de integración.
# R3/R4 deben estar en `base` y en ningún otro trabajo; el experimento R3X solo en `r3x`.
# Se buscan los nombres visibles de las suites (literales que solo existen si se compilaron),
# no los nombres de tipo, que podrían aparecer en la información de depuración de un archivo vacío.
bundle="$(find build/DerivedData/Build/Products -type d -name 'QSymIntegrationTests.xctest' | head -1)"
has() { [[ -n "$bundle" ]] && grep -raqF "$1" "$bundle"; }
compiled_ok=1
for suite in "I-3 · R3 · Carga (aislada)" "I-3 · R4 · Reapertura (aislada)" "I-3 · R3X · Concurrencia controlada (experimento)"; do
  want=no
  [[ ( "$mode" == base || "$mode" == r3cmp ) && "$suite" != *R3X* ]] && want=yes
  [[ ( "$mode" == r3x || "$mode" == r3cmp ) && "$suite" == *R3X* ]] && want=yes
  got=no; has "$suite" && got=yes
  echo "compilado «${suite}»: ${got} (esperado: ${want})" | tee -a "$out/summary.txt"
  [[ "$got" == "$want" ]] || compiled_ok=0
done
if [[ -z "$bundle" || $compiled_ok -ne 1 ]]; then
  echo "compilación rc=97 · el paquete de pruebas no contiene exactamente lo esperado para el modo ${mode}: cuenta como fallo" | tee -a "$out/summary.txt"
fi

if [[ "$mode" == i6 ]]; then
  bash scripts/ci/i3-runs.sh
else
  npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
    --only auth,firestore --project demo-qsym "bash scripts/ci/i3-runs.sh" 2>&1 | tee "$out/emulators.log"
  mv -f firestore-debug.log "$out/" 2>/dev/null || true
fi

echo "== Resumen" ; cat "$out/summary.txt"
failed=$(grep -c ' rc=[1-9]' "$out/summary.txt" || true)
echo "Ejecuciones con fallo: $failed (ninguna se descarta; ver $out/summary.txt)"
[[ "$failed" -eq 0 ]]
