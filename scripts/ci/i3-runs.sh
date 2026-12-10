#!/usr/bin/env bash
# Se ejecuta dentro de «firebase emulators:exec» (ver i3-investigation.sh). Sin set -e: cada
# ejecución se registra, falle o no, y todas se ejecutan.
set -uo pipefail
out="${I3_OUT:?}"; udid="${I3_UDID:?}"
common=(-project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")

run() { # etiqueta, suite
  local label="$1" suite="$2" start=$SECONDS rc
  xcodebuild test-without-building "${common[@]}" -resultBundlePath "$out/$label.xcresult" \
    -only-testing:"QSymIntegrationTests/$suite" >"$out/$label.log" 2>&1
  rc=$?
  local issues tests zero retries
  issues=$(grep -c '✘ Test .* recorded an issue' "$out/$label.log" || true)
  tests=$(grep -aE '(✔|✘) Test run with [0-9]+ tests' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests.*/\1/')
  zero=$(grep -ac '127\.0\.0\.1:0[ /]' "$out/$label.log" || true)
  retries=$(grep -ac 'EVIDENCIA I-3 peer · reintento' "$out/$label.log" || true)
  echo "$label rc=$rc $((SECONDS - start))s pruebas=${tests:-?} incidencias=$issues puerto0=$zero reintentos_peer=$retries" | tee -a "$out/summary.txt"
  grep -a '✘ Test .* recorded an issue' "$out/$label.log" | sed 's/^/    /' | cut -c1-300 | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA I-3 (R[0-9]|peer|proxy · (startListener|reapertura FALLIDA)).*' "$out/$label.log" \
    | grep -avE 'startListener devuelve tras [0-9]{1,3} ms · listo=true' | sed 's/^/    /' | cut -c1-300 | tee -a "$out/summary.txt"
  # Latencias de todos los proxys de la ejecución (ms hasta que startListener devuelve).
  local lat
  lat=$(grep -aoE 'startListener devuelve tras [0-9]+ ms' "$out/$label.log" | grep -oE '[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$lat" ]] && echo "    latencias_startListener_ms: $lat" | tee -a "$out/summary.txt"
  return 0
}

run R TCPToggleProxyTests
for i in $(seq 1 10); do
  run "red-$i" NetworkInterruptionTests
  run "persistencia-$i" PersistenceIntegrationTests
done
