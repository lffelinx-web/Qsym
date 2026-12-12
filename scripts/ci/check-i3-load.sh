#!/usr/bin/env bash
# I-3 · R3/R4 obligatorias (docs/C5-RECOVERY-PLAN-001-C5.md §3 y §4.1). Uso: check-i3-load.sh <udid>
#
# Opción A: R3 (200 proxys) y R4 (100 reaperturas) solo se compilan con QSYM_I3_LOAD_TESTS, en este
# trabajo y en ningún otro. Este script:
#   1. compila las pruebas con QSYM_I3_LOAD_TESTS;
#   2. comprueba por símbolos que R3 y R4 están compiladas (verificador con `swift demangle`, con
#      control positivo, control negativo y comprobación de la traducción);
#   3. ejecuta R3 5 veces y R4 una vez, cada una aislada en su proceso, con Firebase Emulator Suite
#      (proyecto demo-qsym), y verifica en cada una: su evidencia de cierre, exactamente 1 prueba
#      ejecutada y 0 omitidas (registro y .xcresult).
# Criterios originales: los plazos internos de las pruebas (5 s) no cambian y no hay reintentos. El
# límite por ejecución (1800 s) solo acota un proceso colgado; superarlo cuenta como fallo.
# Cualquier fallo, ejecución incompleta u omitida hace fallar el trabajo. Extraído del modo `base` de
# la investigación (scripts de la rama investigation/i3-tcp-proxy), sin baterías.
set -uo pipefail

if [[ "${1:-}" == --run ]]; then
  phase=run; udid="${2:?UDID requerido}"
else
  phase=build; udid="${1:?UDID requerido}"
fi
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
out=build/ci/i3-load
derived=build/DerivedData-i3-load
summary="$out/summary.txt"
mkdir -p "$out"
common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath "$derived"
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")
LIMIT=1800

log() { echo "$*" | tee -a "$summary"; }

# Verificador de lo compilado: símbolos definidos (`nm -U`) de los binarios Mach-O del paquete de
# pruebas de integración, traducidos con `swift demangle`, buscando `QSymIntegrationTests.<Suite>`.
check_compiled() {
  local bundle symbols demangled bin suite n ok=1 module=QSymIntegrationTests
  bundle="$(find "$derived/Build/Products" -type d -name 'QSymIntegrationTests.xctest' 2>/dev/null | head -1)"
  [[ -n "$bundle" ]] || { log "verificador: no se encontró QSymIntegrationTests.xctest · comprobación no válida"; return 1; }
  symbols="$(mktemp)"; demangled="$(mktemp)"
  while IFS= read -r bin; do
    file -b "$bin" | grep -q 'Mach-O' || continue
    log "verificador: binario examinado ${bin#"$bundle"/}"
    nm -U "$bin" 2>/dev/null >> "$symbols" || true
  done < <(find "$bundle" -type f)
  if ! xcrun swift demangle < "$symbols" > "$demangled" 2>/dev/null; then
    log "verificador: swift demangle no se pudo ejecutar · comprobación no válida"; ok=0
  fi
  n=$(grep -cF "${module}." "$demangled" || true)
  if [[ "${n:-0}" -gt 0 ]]; then
    log "verificador: ${n} símbolos traducidos del módulo ${module}"
  else
    log "verificador: ningún símbolo traducido del módulo ${module} · comprobación no válida"; ok=0
  fi
  if grep -qF "${module}.TCPToggleProxyTests" "$demangled"; then
    log "compilado (control positivo) «TCPToggleProxyTests»: yes (esperado: yes)"
  else
    log "compilado (control positivo) «TCPToggleProxyTests»: no (esperado: yes) · comprobación no válida"; ok=0
  fi
  if grep -qF "${module}.I3SuiteInexistenteControlNegativo" "$demangled"; then
    log "compilado (control negativo) «I3SuiteInexistenteControlNegativo»: yes (esperado: no) · comprobación no válida"; ok=0
  else
    log "compilado (control negativo) «I3SuiteInexistenteControlNegativo»: no (esperado: no)"
  fi
  for suite in TCPToggleProxyR3Tests TCPToggleProxyR4Tests; do
    if grep -qF "${module}.${suite}" "$demangled"; then
      log "compilado «${suite}»: yes (esperado: yes)"
    else
      log "compilado «${suite}»: no (esperado: yes)"; ok=0
    fi
  done
  rm -f "$symbols" "$demangled"
  [[ $ok -eq 1 ]] && { log "verificador: conforme"; return 0; }
  log "verificador: NO CONFORME · cuenta como fallo"; return 1
}

# Una ejecución aislada: run <etiqueta> <Objetivo/Suite> <evidencia obligatoria>
failures=0
run() {
  local label="$1" only="$2" evidence="$3" start=$SECONDS xpid hung=0 rc ran skipped_log summary_json x_total x_skipped ok=1
  xcodebuild test-without-building "${common[@]}" -resultBundlePath "$out/$label.xcresult" \
    -only-testing:"$only" >"$out/$label.log" 2>&1 &
  xpid=$!
  while kill -0 "$xpid" 2>/dev/null; do
    if [[ $((SECONDS - start)) -ge $LIMIT ]]; then hung=1; break; fi
    sleep 5
  done
  if [[ $hung -eq 1 ]]; then
    ps -axo pid,etime,pcpu,command | grep -E 'xcodebuild|xctest|QSym' | grep -v grep | cut -c1-200 > "$out/$label.procesos.txt"
    kill -TERM "$xpid" 2>/dev/null; sleep 30; kill -KILL "$xpid" 2>/dev/null
  fi
  wait "$xpid"; rc=$?
  [[ $hung -eq 1 ]] && { rc=124; log "${label}: COLGADA (límite de ${LIMIT} s): cuenta como fallo"; }
  grep -aqF "$evidence" "$out/$label.log" || { ok=0; log "${label}: falta la evidencia «${evidence}»: cuenta como fallo"; }
  ran=$(grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')
  skipped_log=$(grep -acE '(➜|↳).* skipped' "$out/$label.log" || true)
  summary_json=$(xcrun xcresulttool get test-results summary --path "$out/$label.xcresult" 2>/dev/null || true)
  x_total=$(printf '%s' "$summary_json" | jq -r '.totalTestCount // empty' 2>/dev/null || true)
  x_skipped=$(printf '%s' "$summary_json" | jq -r '.skippedTests // empty' 2>/dev/null || true)
  [[ "${ran:-}" == 1 && "${x_total:-}" == 1 && "$skipped_log" == 0 && "${x_skipped:-}" == 0 ]] || ok=0
  [[ $rc -eq 0 && $ok -eq 1 ]] || failures=$((failures + 1))
  log "${label} rc=${rc} $((SECONDS - start))s · pruebas registro=${ran:-?} xcresult=${x_total:-?} · omitidas registro=${skipped_log} xcresult=${x_skipped:-?} (exigido: 1 ejecutada, 0 omitidas) · $([[ $rc -eq 0 && $ok -eq 1 ]] && echo conforme || echo 'NO CONFORME: cuenta como fallo')"
  grep -a '✘ Test .* recorded an issue' "$out/$label.log" | sed 's/^/    /' | cut -c1-300 | tee -a "$summary"
  grep -aoE 'EVIDENCIA I-3 (R3|R4) .*' "$out/$label.log" | sed 's/^/    /' | cut -c1-300 | tee -a "$summary"
  return 0
}

if [[ "$phase" == build ]]; then
  : > "$summary"
  log "== I-3 · R3/R4 obligatorias · commit $(git rev-parse --short HEAD) · equipo $(sysctl -n hw.model), $(sysctl -n hw.ncpu) núcleos"
  SECONDS=0
  xcodebuild build-for-testing "${common[@]}" \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_LOAD_TESTS' >"$out/build.log" 2>&1
  rc=$?
  log "build-for-testing (QSYM_I3_LOAD_TESTS) rc=${rc} ${SECONDS}s"
  [[ $rc -eq 0 ]] || { tail -40 "$out/build.log"; exit 1; }
  check_compiled || exit 1
  npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
    --only auth,firestore --project demo-qsym "bash scripts/ci/check-i3-load.sh --run $udid" 2>&1 | tee "$out/emulators.log"
  status=${PIPESTATUS[0]}
  mv -f firestore-debug.log "$out/" 2>/dev/null || true
  echo "== Resumen"; cat "$summary"
  exit "$status"
fi

# Fase de ejecución (dentro de emulators:exec). xcodebuild reenvía TEST_RUNNER_* sin el prefijo.
export TEST_RUNNER_QSYM_INTEGRATION=1
export TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60
export TEST_RUNNER_QSYM_I3_EXPERIMENT=1
for i in 1 2 3 4 5; do
  run "R3-$i" QSymIntegrationTests/TCPToggleProxyR3Tests "EVIDENCIA I-3 R3 · cierre"
done
run R4 QSymIntegrationTests/TCPToggleProxyR4Tests "EVIDENCIA I-3 R4 · cierre"
log "R3/R4: ejecuciones con fallo=${failures} de 6"
[[ $failures -eq 0 ]]
