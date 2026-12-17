#!/bin/bash
# CM-005C · Ejecuta UNA vez el experimento A/B/C y lo clasifica. Compatible con Bash 3.2 (macOS).
# Uso: cm005-run.sh <UDID>      (variables: CM005_REPETITIONS, CM005_BUDGET_SECONDS)
# Compila las pruebas con QSYM_CM005_EXPERIMENT y usa el emulador de Firebase (demo-qsym, 127.0.0.1). Sin reintentos.
# Orden: casos negativos del límite → experimento principal → serie aparte de metadatos (informativa: nunca cambia la
# clasificación, ni siquiera si falla o agota el presupuesto).
# Todo se escribe en build/ci/cm005-privado; solo pasa a build/ci/cm005 (lo publicable) tras la revisión de privacidad.
# La consola recibe únicamente mensajes fijos y archivos que superaron esa revisión.
# Salida: 0 COMPATIBLE · 10 REFUTADO · 20 INCONCLUSO (también por compilación, pruebas, evidencia o privacidad)
#         30 detenido por presupuesto antes de terminar el experimento principal
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); source "$here/cm005-lib.sh"
out=build/ci/cm005-privado; public=build/ci/cm005; derived=build/DerivedData-cm005
common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath "$derived" -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)

suite() { # nombre, suite, pruebas exigidas
  xcodebuild test-without-building "${common[@]}" -destination "platform=iOS Simulator,id=$udid" \
    -resultBundlePath "$out/$1.xcresult" -only-testing:"QSymIntegrationTests/$2" > "$out/$1.log" 2>&1
  local rc=$? got
  xcrun xcresulttool get test-results summary --path "$out/$1.xcresult" > "$out/$1.json" 2>/dev/null
  got=$(jq -r '"\(.result) \(.totalTestCount) \(.passedTests) \(.failedTests) \(.skippedTests) \(.expectedFailures)"' "$out/$1.json" 2>/dev/null | tr -d '\r')
  [[ $rc -eq 0 && "$got" == "Passed $3 $3 0 0 0" ]] && return 0
  echo "ERROR: $2: rc=${rc}, resultado «${got:-ausente}»; se exige «Passed $3 $3 0 0 0»"; return 1
}
if [[ "${1:-}" == --inner ]]; then   # dentro de emulators:exec; cada suite, en su propio proceso
  udid="$2"
  export TEST_RUNNER_QSYM_INTEGRATION=1 TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1 TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60
  export TEST_RUNNER_QSYM_CM005_REPETITIONS="$CM005_REPETITIONS"
  suite limite CM005RemovalLimitTests 7 || exit 1
  suite variantes CM005VariantTests 1 || exit 1
  : > "$out/principal.ok"
  suite metadatos CM005MetadataTests 1 && : > "$out/metadatos.ok"
  exit 0
fi

udid="${1:?UDID requerido}"; export CM005_REPETITIONS="${CM005_REPETITIONS:?}"; budget="${CM005_BUDGET_SECONDS:?}"
if [[ -e "$out" || -e "$public" ]]; then echo "ERROR: ya hubo una ejecución; no se admiten repeticiones"; exit 20; fi
mkdir -p "$out" "$public" || exit 20
quiet "$out/interno.log"; SECONDS=0; meta="no disponibles"; say "Experimento en curso; los registros se publican como artefactos tras su revisión."
# El veredicto se escribe al final, después de conservar la evidencia y de revisar la privacidad.
verdict() { # clasificación, código
  local class="$1" code="$2" rc name
  "$here/cm005-privacy.sh" "$out" "$public" > "$public/privacidad.txt"; rc=$?
  # Los .xcresult contienen la misma salida que su registro: solo se publican si ese registro pasó la revisión.
  for name in limite variantes metadatos; do
    if [[ -e "$out/$name.log" && ! -e "$public/$name.log" ]]; then rc=2
    elif [[ -e "$out/$name.xcresult.tar.gz" ]]; then cp "$out/$name.xcresult.tar.gz" "$public/"; fi
  done
  if [[ $rc -eq 2 ]]; then class="INCONCLUSO (privacidad)"; code=20; fi
  { echo "clasificacion=${class}"; echo "metadatos=${meta}"; echo "repeticiones=${CM005_REPETITIONS}"; echo "duracion_s=${SECONDS}"; } > "$public/resultado.txt"
  for name in metadatos clasificacion huellas privacidad resultado; do show "$name.txt"; done
  exit "$code"; }
[[ "$CM005_REPETITIONS" =~ ^[1-9][0-9]?$ ]] || { say "ERROR: CM005_REPETITIONS no válido"; verdict INCONCLUSO 20; }

work() {
  xcodebuild build-for-testing "${common[@]}" -destination "platform=iOS Simulator,id=$udid" \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_CM005_EXPERIMENT' > "$out/build.log" 2>&1 || { echo "ERROR: no compila"; return 1; }
  npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION:?}" emulators:exec --config firebase.c0-draft.json \
    --only auth,firestore --project demo-qsym "scripts/ci/check-rules-compile.sh && bash scripts/codemagic/cm005-run.sh --inner $udid" > "$out/emulators.log" 2>&1
}
supervise "$budget" work; rc=$?
mv -f firestore-debug.log "$out/" 2>/dev/null
if [[ ! -e "$out/principal.ok" ]]; then
  [[ $rc -eq 124 ]] && verdict "INCONCLUSO (presupuesto agotado)" 30
  say "ERROR: el experimento principal no terminó (rc=${rc})"; verdict INCONCLUSO 20
fi
[[ $rc -eq 0 || $rc -eq 124 ]] || { say "ERROR: fallo al cerrar el emulador (rc=${rc})"; verdict INCONCLUSO 20; }
if [[ -e "$out/metadatos.ok" ]] && keep "$out" metadatos.xcresult >> "$out/huellas.txt"; then meta=disponibles; fi
LC_ALL=C grep -aE '^CM005M\|' "$out/metadatos.log" 2>/dev/null | tr -d '\r' > "$out/metadatos.txt"

for name in limite variantes; do
  keep "$out" "$name.xcresult" >> "$out/huellas.txt" || { say "ERROR: ${name}.xcresult no se ha conservado de forma verificable"; verdict INCONCLUSO 20; }
done
"$here/cm005-classify.sh" "$out/variantes.log" "$CM005_REPETITIONS" > "$out/clasificacion.txt"; code=$?
case $code in 0) verdict COMPATIBLE 0;; 10) verdict REFUTADO 10;; *) verdict INCONCLUSO 20;; esac
