#!/usr/bin/env bash
# Se ejecuta desde i3-investigation.sh (dentro de «firebase emulators:exec» salvo en el modo i6).
# Sin set -e: cada ejecución se registra, falle o no, y todas se ejecutan.
set -uo pipefail
out="${I3_OUT:?}"; udid="${I3_UDID:?}"; mode="${I3_MODE:?}"
common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")

run() { # etiqueta, objetivo/suite[, línea de evidencia obligatoria[, número de pruebas exigido]]
  local label="$1" only="$2" required="${3:-}" expected="${4:-}" start=$SECONDS rc load
  load="$(sysctl -n vm.loadavg)"
  xcodebuild test-without-building "${common[@]}" -resultBundlePath "$out/$label.xcresult" \
    -only-testing:"$only" >"$out/$label.log" 2>&1
  rc=$?
  # Una prueba obligatoria que no llegó a ejecutarse (p. ej. omitida) cuenta como fallo, nunca como éxito.
  if [[ $rc -eq 0 && -n "$required" ]] && ! grep -aqF "$required" "$out/$label.log"; then
    rc=99
    echo "${label}: NO SE EJECUTÓ (falta «${required}»): cuenta como fallo" | tee -a "$out/summary.txt"
  fi
  # Opción A: para las obligatorias con número de pruebas exigido (R3, R4) se verifica además que se
  # ejecutaron de verdad: exactamente ese número de pruebas ejecutadas y ninguna omitida, según el
  # registro y según el .xcresult. Ausencia, omisión o resultado ilegible cuentan como fallo.
  if [[ -n "$expected" ]]; then
    local ran skipped_log summary x_total x_skipped
    ran=$(grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')
    skipped_log=$(grep -acE '(➜|↳).* skipped' "$out/$label.log" || true)
    summary=$(xcrun xcresulttool get test-results summary --path "$out/$label.xcresult" 2>/dev/null || true)
    x_total=$(printf '%s' "$summary" | jq -r '.totalTestCount // empty' 2>/dev/null || true)
    x_skipped=$(printf '%s' "$summary" | jq -r '.skippedTests // empty' 2>/dev/null || true)
    echo "${label} · ejecución verificada: registro pruebas=${ran:-?} omitidas=${skipped_log} · xcresult total=${x_total:-?} omitidas=${x_skipped:-?} (exigido: ${expected} ejecutada(s), 0 omitidas)" | tee -a "$out/summary.txt"
    if [[ "${ran:-}" != "$expected" || "$skipped_log" != "0" || "${x_total:-}" != "$expected" || "${x_skipped:-}" != "0" ]]; then
      [[ $rc -eq 0 ]] && rc=98
      echo "${label}: NO CONSTA SU EJECUCIÓN COMPLETA: cuenta como fallo" | tee -a "$out/summary.txt"
    fi
  fi
  local issues tests zero retries
  issues=$(grep -c '✘ Test .* recorded an issue' "$out/$label.log" || true)
  tests=$(grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')
  zero=$(grep -ac '127\.0\.0\.1:0[ /]' "$out/$label.log" || true)
  retries=$(grep -ac 'EVIDENCIA I-3 peer · reintento' "$out/$label.log" || true)
  echo "$label rc=$rc $((SECONDS - start))s pruebas=${tests:-?} incidencias=$issues puerto0=$zero reintentos_peer=$retries · loadavg antes: $load" | tee -a "$out/summary.txt"
  grep -aE '(✔|✘) Test run with [0-9]+ tests' "$out/$label.log" | tail -1 | sed 's/^/    /' | cut -c1-200 | tee -a "$out/summary.txt"
  grep -a '✘ Test .* recorded an issue' "$out/$label.log" | sed 's/^/    /' | cut -c1-300 | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA I-3 (R[0-9]|R3X|peer|proxy · (startListener|reapertura FALLIDA|creación rechazada|listener falló|Infraestructura)).*' "$out/$label.log" \
    | grep -avE 'startListener devuelve tras [0-9]{1,3} ms · listo=true' | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  # «listo en» = reanudación de la tarea (mismo significado que en las fases anteriores);
  # «señal .ready en» = llegada de .ready a la cola de red.
  local lat sig reopen srv
  lat=$(grep -aoE '(startListener devuelve tras|listo en) [0-9]+ ms' "$out/$label.log" | grep -oE '[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$lat" && "$mode" != r3x ]] && echo "    latencias_listo_ms: $lat" | tee -a "$out/summary.txt"
  sig=$(grep -aoE 'señal \.ready en -?[0-9]+ ms' "$out/$label.log" | grep -oE -- '-?[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$sig" && "$mode" != r3x ]] && echo "    señal_ready_ms: $sig" | tee -a "$out/summary.txt"
  reopen=$(grep -aoE 'reapertura · puerto=[0-9]+ (intento|intentos)=[0-9]+' "$out/$label.log" | grep -oE '[0-9]+$' | sort -n | uniq -c | awk '{printf "%s×%s ", $1, $2}')
  [[ -n "$reopen" ]] && echo "    reaperturas (veces×intentos): $reopen" | tee -a "$out/summary.txt"
  # I-2: duración de cada transacción real contra el emulador y checkpoints de la prueba.
  srv=$(grep -aoE 'llamada [0-9]+ · servidor · (fin correcto|error) en [0-9]+ ms' "$out/$label.log" | sed -E 's/llamada ([0-9]+) · servidor · (fin correcto|error) en ([0-9]+) ms/\1:\3\2/; s/fin correcto//; s/error/(error)/' | tr '\n' ' ')
  [[ -n "$srv" ]] && echo "    I-2 servidor (llamada:ms): $srv" | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA I-2 t=[0-9]+ ms · (ambos enviados|recibo tardío|cinco llamadas|segundo enviado).*' "$out/$label.log" | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  return 0
}

case "$mode" in
  base)
    # R1, R1b, R2, R5, R6 (dentro de R1) y R7: suite normal.
    run R QSymIntegrationTests/TCPToggleProxyTests "EVIDENCIA I-3 R7"
    # R3 y R4: solo compiladas en este trabajo (opción A); aisladas, una tras otra, cada una en su
    # propio proceso. Obligatorias: evidencia de cierre y exactamente 1 prueba ejecutada, 0 omitidas.
    export TEST_RUNNER_QSYM_I3_EXPERIMENT=1
    run R3 QSymIntegrationTests/TCPToggleProxyR3Tests "EVIDENCIA I-3 R3 · cierre" 1
    run R4 QSymIntegrationTests/TCPToggleProxyR4Tests "EVIDENCIA I-3 R4 · cierre" 1
    unset TEST_RUNNER_QSYM_I3_EXPERIMENT
    for i in $(seq 1 10); do
      run "red-$i" QSymIntegrationTests/NetworkInterruptionTests
      run "persistencia-$i" QSymIntegrationTests/PersistenceIntegrationTests
    done
    ;;
  r3x)
    # 200 creaciones por escenario, cada escenario en su propio proceso. El orden original/corregido
    # se alterna por nivel para no favorecer a ninguno con la deriva del equipo durante el trabajo.
    first=corregido; second=original
    for n in 1 3 10 50 200; do
      for code in "$first" "$second"; do
        export TEST_RUNNER_QSYM_I3_R3X="${code}:${n}"
        run "r3x-${code}-${n}" QSymIntegrationTests/I3ConcurrencyExperiment "EVIDENCIA I-3 R3X · ${code} · simultaneidad=${n} · resumen registrado"
      done
      tmp=$first; first=$second; second=$tmp
    done
    unset TEST_RUNNER_QSYM_I3_R3X
    ;;
  i2)
    for i in $(seq 1 30); do
      run "i2-$i" QSymIntegrationTests/PersistenceIntegrationTests "EVIDENCIA I-2 t="
    done
    ;;
  i6)
    for i in $(seq 1 20); do
      run "i6-$i" QSymInfrastructureTests "Test run with 94 tests"
    done
    ;;
  *) echo "modo desconocido: $mode" >&2; exit 2 ;;
esac
