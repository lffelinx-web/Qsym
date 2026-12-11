#!/usr/bin/env bash
# Se ejecuta dentro de «firebase emulators:exec» (ver i3-investigation.sh). Sin set -e: cada
# ejecución se registra, falle o no, y todas se ejecutan.
set -uo pipefail
out="${I3_OUT:?}"; udid="${I3_UDID:?}"
common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")

run() { # etiqueta, suite[, línea de evidencia obligatoria]
  local label="$1" suite="$2" required="${3:-}" start=$SECONDS rc
  xcodebuild test-without-building "${common[@]}" -resultBundlePath "$out/$label.xcresult" \
    -only-testing:"QSymIntegrationTests/$suite" >"$out/$label.log" 2>&1
  rc=$?
  # Una prueba obligatoria que no llegó a ejecutarse (p. ej. omitida) cuenta como fallo, nunca como éxito.
  if [[ $rc -eq 0 && -n "$required" ]] && ! grep -aqF "$required" "$out/$label.log"; then
    rc=99
    echo "${label}: NO SE EJECUTÓ (falta «${required}»): cuenta como fallo" | tee -a "$out/summary.txt"
  fi
  local issues tests zero retries
  issues=$(grep -c '✘ Test .* recorded an issue' "$out/$label.log" || true)
  tests=$(grep -aE '(✔|✘) Test run with [0-9]+ tests' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests.*/\1/')
  zero=$(grep -ac '127\.0\.0\.1:0[ /]' "$out/$label.log" || true)
  retries=$(grep -ac 'EVIDENCIA I-3 peer · reintento' "$out/$label.log" || true)
  echo "$label rc=$rc $((SECONDS - start))s pruebas=${tests:-?} incidencias=$issues puerto0=$zero reintentos_peer=$retries" | tee -a "$out/summary.txt"
  grep -a '✘ Test .* recorded an issue' "$out/$label.log" | sed 's/^/    /' | cut -c1-300 | tee -a "$out/summary.txt"
  # Fase 1 (original): «startListener devuelve tras N ms …». Fase 2 (corregido): «creado … listo en N ms»,
  # «creación rechazada», «reapertura · … intentos=N», «listener falló después», «no se pudo reabrir».
  grep -aoE 'EVIDENCIA I-3 (R[0-9]|peer|proxy · (startListener|reapertura FALLIDA|creación rechazada|listener falló|Infraestructura)).*' "$out/$label.log" \
    | grep -avE 'startListener devuelve tras [0-9]{1,3} ms · listo=true' | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  # Latencias de todos los proxys de la ejecución: «listo en» = reanudación de la tarea (mismo
  # significado que en las fases anteriores); «señal .ready en» = llegada de .ready a la cola de red.
  local lat sig reopen
  lat=$(grep -aoE '(startListener devuelve tras|listo en) [0-9]+ ms' "$out/$label.log" | grep -oE '[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$lat" ]] && echo "    latencias_listo_ms: $lat" | tee -a "$out/summary.txt"
  sig=$(grep -aoE 'señal \.ready en -?[0-9]+ ms' "$out/$label.log" | grep -oE -- '-?[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$sig" ]] && echo "    señal_ready_ms: $sig" | tee -a "$out/summary.txt"
  reopen=$(grep -aoE 'reapertura · puerto=[0-9]+ (intento|intentos)=[0-9]+' "$out/$label.log" | grep -oE '[0-9]+$' | sort -n | uniq -c | awk '{printf "%s×%s ", $1, $2}')
  [[ -n "$reopen" ]] && echo "    reaperturas (veces×intentos): $reopen" | tee -a "$out/summary.txt"
  return 0
}

# R1, R1b, R2, R5, R6 (dentro de R1) y R7: suite normal.
run R TCPToggleProxyTests "EVIDENCIA I-3 R7"
# R3 y R4: aisladas, una tras otra, cada una en su propio proceso. Obligatorias.
export TEST_RUNNER_QSYM_I3_EXPERIMENT=1
run R3 TCPToggleProxyR3Tests "EVIDENCIA I-3 R3 · cierre"
run R4 TCPToggleProxyR4Tests "EVIDENCIA I-3 R4 · cierre"
unset TEST_RUNNER_QSYM_I3_EXPERIMENT
for i in $(seq 1 10); do
  run "red-$i" NetworkInterruptionTests
  run "persistencia-$i" PersistenceIntegrationTests
done
