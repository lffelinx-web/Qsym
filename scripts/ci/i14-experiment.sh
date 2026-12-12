#!/usr/bin/env bash
# I-14 · Ejecución experimental comparativa acotada (autorizada por LF’AZ, opción A). Uso: i14-experiment.sh <udid>
#
# Pregunta: el fallo de `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` en 48993494503
# (C seguía en `catchingUp` a los 3 s), ¿es una regresión de I-8, un defecto real de aislamiento o una
# dependencia temporal de la prueba?
#
# Dos variantes, compiladas en carpetas aparte:
#  - actual:   el código de First Connection tal cual (retirada asíncrona del listener, I-8);
#  - anterior: CONTROL EXPERIMENTAL. Solo en el equipo de la CI, `FirestoreMessageRepository.swift` se
#              sustituye por el de 6a48ab4 (retirada síncrona en `onTermination`, igual que d2d302b), más
#              la definición de `LiveListenerLifecycle`, que esa versión no usa pero que las pruebas
#              necesitan. El archivo se restaura y se comprueba que vuelve a ser idéntico al del commit.
#              El repositorio no cambia: no es una modificación del código de producción.
# El resto (incluido `FirestoreConversationRepository.swift`, que esta prueba no usa) es idéntico.
#
# Repeticiones: 10 por variante, alternadas (actual-1, anterior-1, actual-2, …), cada una en su proceso,
# con las 63 pruebas de integración salvo las dos de regresión de I-8 (que con la variante anterior pueden
# bloquearse por diseño). Mismo emulador para todas. Plazos y criterios originales: la prueba conserva su
# espera de 3 s y sus comprobaciones; solo se añade registro y la vigilancia del aislamiento.
# El límite por repetición (1200 s) solo acota un proceso colgado; superarlo cuenta como fallo.
# No hay reintentos ni repeticiones adicionales. El trabajo falla si cualquier repetición falla o queda
# incompleta; los fallos se conservan como datos.
set -uo pipefail

if [[ "${1:-}" == --run ]]; then phase=run; udid="${2:?UDID requerido}"; else phase=build; udid="${1:?UDID requerido}"; fi
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
out=build/ci/i14
summary="$out/summary.txt"
REPS=10
LIMIT=1200
EXPECTED=63
repo_file=Packages/QSymKit/Sources/QSymInfrastructure/Firebase/FirestoreMessageRepository.swift
pre_fix=6a48ab4229a3e46e072dc1fe36343c17df3231a2
mkdir -p "$out"
log() { echo "$*" | tee -a "$summary"; }
# Argumentos comunes de xcodebuild para una variante (array: el destino contiene un espacio).
set_args() { args=(-project QSym.xcodeproj -scheme QSym -derivedDataPath "build/DerivedData-i14-$1"
  -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile -destination "platform=iOS Simulator,id=$udid"); }

if [[ "$phase" == build ]]; then
  : > "$summary"
  log "== I-14 · ejecución comparativa · commit $(git rev-parse --short HEAD) · equipo $(sysctl -n hw.model), $(sysctl -n hw.ncpu) núcleos"
  SECONDS=0
  set_args actual
  xcodebuild build-for-testing "${args[@]}" >"$out/build-actual.log" 2>&1; rc=$?
  log "build-for-testing actual rc=${rc} ${SECONDS}s"
  [[ $rc -eq 0 ]] || { tail -40 "$out/build-actual.log"; exit 1; }

  backup="$(mktemp)"; cp "$repo_file" "$backup"; shape_ok=1
  git fetch --no-tags --depth=1 origin "$pre_fix" >"$out/fetch-anterior.log" 2>&1
  git show "${pre_fix}:${repo_file}" > "$repo_file" 2>>"$out/fetch-anterior.log" || shape_ok=0
  { echo; sed -n '/^\/\/\/ I-8 · Ciclo de vida de una escucha en vivo/,$p' "$backup"; } >> "$repo_file"
  grep -qF 'continuation.onTermination = { _ in box.registration.remove() }' "$repo_file" || shape_ok=0
  grep -qF 'final class LiveListenerLifecycle' "$repo_file" || shape_ok=0
  grep -qF 'lifecycle.attach' "$repo_file" && shape_ok=0
  if [[ $shape_ok -eq 1 ]]; then
    log "variante anterior preparada: ${repo_file##*/} de ${pre_fix:0:7} (retirada síncrona en onTermination) + definición de LiveListenerLifecycle sin usar"
    SECONDS=0
    set_args anterior
    xcodebuild build-for-testing "${args[@]}" >"$out/build-anterior.log" 2>&1; rc=$?
    log "build-for-testing anterior rc=${rc} ${SECONDS}s"
  else
    rc=92; log "variante anterior: no tiene la forma esperada · cuenta como fallo"
  fi
  cp "$backup" "$repo_file"; rm -f "$backup"
  if git diff --quiet -- "$repo_file"; then log "archivo restaurado: idéntico al del commit"
  else log "restauración: el archivo NO quedó idéntico al del commit · cuenta como fallo"; exit 1; fi
  [[ $rc -eq 0 ]] || { tail -40 "$out/build-anterior.log" 2>/dev/null; exit 1; }

  npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
    --only auth,firestore --project demo-qsym "bash scripts/ci/i14-experiment.sh --run $udid" 2>&1 | tee "$out/emulators.log"
  status=${PIPESTATUS[0]}
  mv -f firestore-debug.log "$out/" 2>/dev/null || true
  echo "== Resumen"; cat "$summary"
  exit "$status"
fi

# Fase de ejecución (dentro de emulators:exec). xcodebuild reenvía TEST_RUNNER_* sin el prefijo.
export TEST_RUNNER_QSYM_INTEGRATION=1
export TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60
suites=(ConversationIntegrationTests EmulatorIntegrationTests IdentityIntegrationTests IdentityRulesAuditTests
        IdentityRulesTests MessagingIntegrationTests NetworkInterruptionTests PersistenceIntegrationTests
        SecurityIsolationIntegrationTests TCPToggleProxyTests)
only=(); for s in "${suites[@]}"; do only+=("-only-testing:QSymIntegrationTests/$s"); done
failures=0; incomplete=0; switch_fail_actual=0; switch_fail_anterior=0; violations_total=0

run() {
  local variant="$1" i="$2" label="$1-$2" start=$SECONDS xpid hung=0 rc ran skipped_log x_total x_skipped json ok=1 sw v args
  export TEST_RUNNER_QSYM_I14_VARIANT="$variant"
  log "-- ${label} · carga antes: $(sysctl -n vm.loadavg)"
  set_args "$variant"
  xcodebuild test-without-building "${args[@]}" -resultBundlePath "$out/$label.xcresult" "${only[@]}" >"$out/$label.log" 2>&1 &
  xpid=$!
  while kill -0 "$xpid" 2>/dev/null; do
    if [[ $((SECONDS - start)) -ge $LIMIT ]]; then hung=1; break; fi
    sleep 5
  done
  if [[ $hung -eq 1 ]]; then
    ps -axo pid,etime,pcpu,command | grep -E 'xcodebuild|xctest|QSym' | grep -v grep | cut -c1-200 > "$out/$label.procesos.txt"
    kill -TERM "$xpid" 2>/dev/null; sleep 30; kill -KILL "$xpid" 2>/dev/null
    pkill -KILL -f 'QSymIntegrationHost' 2>/dev/null
  fi
  wait "$xpid"; rc=$?
  [[ $hung -eq 1 ]] && { rc=124; log "${label}: COLGADA (límite de ${LIMIT} s) · cuenta como fallo"; }
  ran=$(grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')
  skipped_log=$(grep -acE '(➜|↳).* skipped' "$out/$label.log" || true)
  json=$(xcrun xcresulttool get test-results summary --path "$out/$label.xcresult" 2>/dev/null || true)
  x_total=$(printf '%s' "$json" | jq -r '.totalTestCount // empty' 2>/dev/null || true)
  x_skipped=$(printf '%s' "$json" | jq -r '.skippedTests // empty' 2>/dev/null || true)
  [[ "${ran:-}" == "$EXPECTED" && "${x_total:-}" == "$EXPECTED" && "$skipped_log" == 0 && "${x_skipped:-}" == 0 ]] || { ok=0; incomplete=$((incomplete + 1)); }
  grep -aqF 'EVIDENCIA I-14 resumen' "$out/$label.log" || { ok=0; log "${label}: falta «EVIDENCIA I-14 resumen» · cuenta como fallo"; }
  if grep -aqE '✘ Test "Otra identidad en la misma instancia del SDK.*failed' "$out/$label.log"; then
    sw=FALLA; [[ "$variant" == actual ]] && switch_fail_actual=$((switch_fail_actual + 1)) || switch_fail_anterior=$((switch_fail_anterior + 1))
  else sw=pasa; fi
  v=$(grep -aoE 'violaciones de aislamiento=[0-9]+' "$out/$label.log" | tail -1 | sed 's/.*=//'); violations_total=$((violations_total + ${v:-0}))
  [[ $rc -eq 0 && $ok -eq 1 ]] || failures=$((failures + 1))
  log "${label} rc=${rc} $((SECONDS - start))s · pruebas registro=${ran:-?} xcresult=${x_total:-?} (esperadas ${EXPECTED}) · omitidas registro=${skipped_log} xcresult=${x_skipped:-?} · cambio de identidad: ${sw} · «Backend didn't respond»: $(grep -acF "Backend didn't respond" "$out/$label.log")"
  grep -a '✘ Test .* recorded an issue' "$out/$label.log" | sed 's/^/    /' | cut -c1-320 | tee -a "$summary"
  grep -aE 'EVIDENCIA .*I-14' "$out/$label.log" | grep -aE 'resumen|cola de retirada|sincronizador de B terminado|inicio del sincronizador de C|vigilancia|estado del sincronizador de C →' | sed 's/^/    /' | cut -c1-600 | tee -a "$summary"
  grep -aoE 'EVIDENCIA I-17 cambio t=[0-9]+ ms .*(cierre de sesión de B|creación de la identidad C) · fin.*' "$out/$label.log" | sed 's/^/    /' | cut -c1-200 | tee -a "$summary"
  return 0
}

for i in $(seq 1 "$REPS"); do
  run actual "$i"
  run anterior "$i"
done
log "== I-14 · repeticiones con fallo o incompletas=${failures} de $((2 * REPS)) (incompletas ${incomplete}) · fallos del cambio de identidad: actual ${switch_fail_actual}/${REPS}, anterior ${switch_fail_anterior}/${REPS} · violaciones de aislamiento=${violations_total}"
[[ $failures -eq 0 ]]
