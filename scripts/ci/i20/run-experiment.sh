#!/usr/bin/env bash
# I-20 · Orquestador del experimento C12/C4 (K3-011 · A2-L). Uso: run-experiment.sh <udid>
#
# Solo Pista A: no cambia código operativo, plazos, aserciones ni parámetros de las 308 pruebas.
# Configuración en scripts/ci/i20/experiment.conf (o en el fichero de QSYM_I20_CONF).
#
# Para cada repetición:
#   · simulador: se detienen y desinstalan las apps de prueba y se restablece el llavero;
#   · emulador: emulators:exec nuevo (estado en memoria, sin import/export), con los puertos libres
#     antes de arrancar y el emulador vacío antes de las pruebas (emulator-guard.sh);
#   · registros propios en build/ci/i20/job<N>/<n>-<brazo>/ (consola con marcas de tiempo, .xcresult,
#     firestore-debug.log y salida de los emuladores), sin sobrescribir nada de otra repetición;
#   · verificación estricta (verify-results.sh) y concurrencia efectiva (i20_report.py).
# Límites externos: cada xcodebuild tiene un vigilante; superarlo cuenta como fallo y se limpian los
# procesos. Un presupuesto interno impide empezar un paso que no quepa en el tiempo restante.
# Solo se publica build/ci/i20/job<N>/upload: texto, tras privacy-scan.sh. Nunca .xcresult.
#
# Salida: 0 experimento completo y válido (aunque haya pruebas fallidas: son datos, y se señalan);
#         1 experimento incompleto o no válido (integridad, brazo no válido, vigilante, presupuesto o
#           privacidad). En ningún caso se relanza nada.
#
# Cada ejecución exporta sus variables TEST_RUNNER_* dentro de un subshell para que no pasen a la
# siguiente: los avisos SC2030/SC2031 describen exactamente ese aislamiento buscado.
# shellcheck disable=SC2030,SC2031
set -uo pipefail

here="scripts/ci/i20"
FIREBASE_TOOLS_VERSION="${FIREBASE_TOOLS_VERSION:-15.38.1}"
HOST_APPS=(com.lfaz.qsym.integration-host com.lfaz.qsym.integration-tests com.lfaz.qsym.ui-tests com.lfaz.qsym)
HOST_APPS+=(com.lfaz.qsym.ui-tests.xctrunner)
LIMIT_REP=900 LIMIT_PROBES=900 LIMIT_WIDTH=300 LIMIT_INTEGRITY=1500 LIMIT_BUILD=1200

# Consola con marca de tiempo UTC por línea (mismo formato que los registros de GitHub Actions).
stamp() {
  perl -MPOSIX=strftime -MTime::HiRes=time -ne 'BEGIN { $| = 1 } my $t = time;
    printf "%s.%06dZ %s", strftime("%Y-%m-%dT%H:%M:%S", gmtime($t)), ($t - int($t)) * 1e6, $_'
}

# xc_run <directorio> <límite s> argumentos de xcodebuild… · deja xcodebuild.log y rc.txt
xc_run() {
  local dir="$1" limit="$2" start=$SECONDS xpid hung=0 rc
  shift 2
  mkdir -p "$dir"
  xcodebuild "$@" > >(stamp > "$dir/xcodebuild.log") 2>&1 &
  xpid=$!
  while kill -0 "$xpid" 2>/dev/null; do
    if [[ $((SECONDS - start)) -ge $limit ]]; then hung=1; break; fi
    sleep 5
  done
  if [[ $hung -eq 1 ]]; then
    # shellcheck disable=SC2009 # se quiere la línea de órdenes completa, como en check-i3-load.sh
    ps -axo pid,etime,pcpu,command | grep -E 'xcodebuild|xctest|QSym' | grep -v grep | cut -c1-160 > "$dir/procesos-colgados.txt"
    kill -TERM "$xpid" 2>/dev/null; sleep 20; kill -KILL "$xpid" 2>/dev/null
  fi
  wait "$xpid"; rc=$?
  sleep 1  # deja vaciar el filtro de marcas de tiempo
  [[ $hung -eq 1 ]] && rc=124
  echo "$rc" > "$dir/rc.txt"
  echo "$((SECONDS - start))" > "$dir/seconds.txt"
  return "$rc"
}

# --inner: se ejecuta dentro de emulators:exec. Comprueba que el emulador está vacío y lanza las pruebas.
if [[ "${1:-}" == --inner ]]; then
  udid="$2" dir="$3" derived="$4" limit="$5" only="$6"
  bash "$here/emulator-guard.sh" empty > "$dir/emulator-guard.txt" 2>&1 || { echo 30 > "$dir/rc.txt"; exit 30; }
  args=(test-without-building -project QSym.xcodeproj -scheme QSym -derivedDataPath "$derived"
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid" -resultBundlePath "$dir/run.xcresult")
  [[ "$only" == ALL ]] || args+=("-only-testing:$only")
  xc_run "$dir" "$limit" "${args[@]}"
  exit $?
fi

udid="${1:?UDID requerido}"
env_file="${QSYM_I20_CONF:-$here/experiment.conf}"
# shellcheck source=/dev/null
source "$env_file" || { echo "::error::No se pudo leer ${env_file}"; exit 1; }
job="${QSYM_I20_JOB:-}" mechanism="${QSYM_I20_MECHANISM:-}"
# Presupuesto interno (s), menor que el timeout del paso (80/65 min) y del job (90/75 min).
case "$job" in 1) budget=4500; sequence="C12 C4 C4 C12" ;; 2) budget=3600; sequence="C4 C12 C12 C4" ;;
               3) budget=3600; sequence="C12 C4 C4 C12" ;; *) echo "::error::QSYM_I20_JOB inválido"; exit 1 ;; esac
case "$mechanism" in auto) [[ "$job" == 1 ]] || { echo "::error::auto solo en el job 1"; exit 1; } ;;
                     m1|m2) ;; *) echo "::error::QSYM_I20_MECHANISM inválido"; exit 1 ;; esac

out="build/ci/i20/job${job}"
upload="$out/upload"
derived=build/DerivedData-i20
derived_probes=build/DerivedData-i20-probes
rm -rf "$out"; mkdir -p "$upload"
summary="$upload/summary.md"
incomplete=0
log() { echo "$*" | tee -a "$summary"; }
# K3-013: la salida del verificador y del agregado (que citan datos del .xcresult y del registro) va
# solo a «summary», nunca al registro del job; finish la muestra después de superar privacy-scan.
remaining() { echo $((budget - SECONDS)); }
fits() { # fits <segundos> <paso>
  if [[ $(remaining) -lt $1 ]]; then log "- ${2}: NO EJECUTADO (presupuesto: quedan $(remaining) s, necesita ${1} s)"; incomplete=1; return 1; fi
}
SECONDS=0

# Extracto de un registro solo tras superar la revisión de privacidad (OBS-A2L-02): nunca se
# imprime en el registro del job ni se publica texto sin revisar, tampoco ante un error de compilación.
reviewed_excerpt() { # reviewed_excerpt <registro> <líneas> <nombre>
  local tmpdir
  tmpdir="$(mktemp -d)"
  tail -n "$2" "$1" > "$tmpdir/$3.log" 2>/dev/null || true
  if bash "$here/privacy-scan.sh" "$tmpdir" > /dev/null 2>&1; then
    cat "$tmpdir/$3.log"
    cp "$tmpdir/$3.log" "$upload/$3.log"
  else
    echo "(extracto de ${3} retenido: no supera la revisión de privacidad)"
  fi
  rm -rf "$tmpdir"
}

# Única salida del script: revisa la privacidad de todo lo publicable antes de mostrar nada.
finish() { # finish <código>
  local code="$1"
  [[ $code -eq 0 && $incomplete -ne 0 ]] && code=1
  log ""
  log "- duración $SECONDS s · experimento $([[ $code -eq 0 ]] && echo 'completo y válido' || echo 'INCOMPLETO O NO VÁLIDO')"
  if ! bash "$here/privacy-scan.sh" "$upload" > "$out/privacy.txt" 2>&1; then
    cat "$out/privacy.txt"
    rm -rf "$upload"
    echo "::error::La revisión de privacidad falló: no se publica ningún artefacto."
    exit 1
  fi
  cat "$out/privacy.txt"
  [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && cat "$summary" >> "$GITHUB_STEP_SUMMARY"
  # Copia del resumen en el registro del job (ya revisado): el registro se puede leer aunque el
  # artefacto no sea accesible desde el entorno de revisión.
  echo "== I-20 · resumen revisado"
  for f in "$summary" "$upload/width.json" "$upload/probes/probes.jsonl" "$upload/probes/probes-validation.json"; do
    [[ -f "$f" ]] && { echo "-- ${f#"$upload"/}"; cat "$f"; }
  done
  exit "$code"
}

# Validación estricta (OBS-A2L-03): veredicto presente, legible y con un estado permitido.
require_verdict() { # require_verdict <directorio> <nombre> <estados permitidos, separados por espacios>
  local st
  if ! st=$(jq -er '.status' "$1/verdict.json" 2>/dev/null); then
    log "- ${2}: veredicto ausente o ilegible · NO VÁLIDO"; incomplete=1; return 1
  fi
  case " $3 " in *" $st "*) return 0 ;; esac
  log "- ${2}: veredicto con estado ${st} (permitido: ${3}) · NO VÁLIDO"; incomplete=1; return 1
}

# Muestreo del equipo cada 15 s (carga y presión de memoria; solo texto).
( while true; do
    printf '%s load=%s mem=%s\n' "$(date -u +%FT%TZ)" "$(sysctl -n vm.loadavg 2>/dev/null)" \
      "$(memory_pressure -Q 2>/dev/null | tail -1 | tr -s ' ')"
    sleep 15
  done ) > "$upload/host.txt" 2>&1 &
sampler=$!
trap 'kill "$sampler" 2>/dev/null' EXIT

log "# I-20 · job ${job} · mecanismo solicitado ${mechanism}"
log ""
log "- commit $(git rev-parse --short HEAD) · equipo $(sysctl -n hw.model 2>/dev/null), $(sysctl -n hw.ncpu 2>/dev/null) núcleos · $(xcodebuild -version 2>/dev/null | tr '\n' ' ')"
log "- secuencia ${sequence} · presupuesto interno ${budget} s"

common=(-project QSym.xcodeproj -scheme QSym -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")

# 1. Compilaciones. La normal es la misma que usa la CI; la de sondas, en otro DerivedData.
xc_run "$out/build" "$LIMIT_BUILD" build-for-testing "${common[@]}" -derivedDataPath "$derived"
rc=$?; log "- build-for-testing normal rc=${rc} $(cat "$out/build/seconds.txt") s"
[[ $rc -eq 0 ]] || { reviewed_excerpt "$out/build/xcodebuild.log" 40 build-failure; incomplete=1; finish 1; }
if [[ "$job" == 1 ]]; then
  # shellcheck disable=SC2016 # $(inherited) lo expande xcodebuild, no bash
  xc_run "$out/build-probes" "$LIMIT_BUILD" build-for-testing "${common[@]}" -derivedDataPath "$derived_probes" \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I20_PROBES'
  rc=$?; log "- build-for-testing con QSYM_I20_PROBES rc=${rc} $(cat "$out/build-probes/seconds.txt") s"
  [[ $rc -eq 0 ]] || { reviewed_excerpt "$out/build-probes/xcodebuild.log" 40 build-probes-failure; incomplete=1; finish 1; }
fi

# Aislamiento del simulador antes de cada ejecución.
reset_simulator() { # reset_simulator <directorio>
  local dir="$1" app ok=0
  mkdir -p "$dir"
  {
    xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || ok=1
    for app in "${HOST_APPS[@]}"; do
      xcrun simctl terminate "$udid" "$app" >/dev/null 2>&1 || true
      xcrun simctl uninstall "$udid" "$app" >/dev/null 2>&1 || true
      if xcrun simctl get_app_container "$udid" "$app" >/dev/null 2>&1; then echo "sigue instalada: ${app}"; ok=1; fi
    done
    if xcrun simctl keychain "$udid" reset; then echo "llavero restablecido"; else echo "no se pudo restablecer el llavero"; ok=1; fi
  } > "$dir/simulator-reset.txt" 2>&1
  return "$ok"
}

# Ejecución con emulador propio: emulated <directorio> <DerivedData> <límite> <only|ALL>
emulated() {
  local dir="$1" status
  mkdir -p "$dir"
  if ! bash "$here/emulator-guard.sh" ports-free > "$dir/ports.txt" 2>&1; then echo 31 > "$dir/rc.txt"; return 31; fi
  npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}" emulators:exec --config firebase.c0-draft.json \
    --only auth,firestore --project demo-qsym \
    "bash $here/run-experiment.sh --inner $udid $dir $2 $3 $4" > "$dir/emulators.log" 2>&1
  status=$?
  mv -f firestore-debug.log "$dir/firestore-debug.log" 2>/dev/null || true
  return "$status"
}

# Copia a upload los ficheros de texto de una ejecución; los registros brutos del emulador solo si
# superan por separado la revisión de privacidad.
publish() { # publish <directorio> <nombre>
  local dir="$1" dest="$upload/$2" raw
  mkdir -p "$dest"
  for f in xcodebuild.log rc.txt seconds.txt ports.txt emulator-guard.txt simulator-reset.txt procesos-colgados.txt \
           verdict.json metrics.json metrics.md rep.json; do
    [[ -f "$dir/$f" ]] && cp "$dir/$f" "$dest/"
  done
  raw="$(mktemp -d)"
  for f in emulators.log firestore-debug.log; do [[ -f "$dir/$f" ]] && cp "$dir/$f" "$raw/"; done
  if bash "$here/privacy-scan.sh" "$raw" > "$dest/raw-privacy.txt" 2>&1; then
    mkdir -p "$dest/raw"; cp "$raw"/* "$dest/raw/" 2>/dev/null || true
  else
    echo "registros brutos del emulador retenidos: no superan la revisión de privacidad" >> "$dest/raw-privacy.txt"
  fi
  rm -rf "$raw"
}

# 2. Calibración de M1 (sin emulador): P-WIDTH sin límite y con ancho 4.
decision="$mechanism"
width_isolation=conforme
if [[ "$job" == 1 ]]; then
  for variant in unlimited limited; do
    dir="$out/width-$variant"
    fits $((LIMIT_WIDTH + 60)) "P-WIDTH ${variant}" || continue
    if ! reset_simulator "$dir"; then
      log "- P-WIDTH ${variant}: aislamiento del simulador NO conforme · NO VÁLIDO"; incomplete=1; width_isolation=fallo
    fi
    (
      export TEST_RUNNER_QSYM_I20_WIDTH_RUN=1 TEST_RUNNER_QSYM_I20_TRACE=1
      [[ "$variant" == limited ]] && export TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=4
      xc_run "$dir" "$LIMIT_WIDTH" test-without-building "${common[@]}" -derivedDataPath "$derived_probes" \
        -resultBundlePath "$dir/run.xcresult" -only-testing:QSymIntegrationTests/I20WidthCalibrationTests
    )
    bash "$here/verify-results.sh" --label "width-${variant}" --log-only --log "$dir/xcodebuild.log" \
      --expected-swift-tests 1 --expected-swift-suites 1 --out "$dir/verdict.json" >> "$summary" 2>&1
    publish "$dir" "width-$variant"
  done
  python3 "$here/i20_report.py" width "$out/width-unlimited/xcodebuild.log" "$out/width-limited/xcodebuild.log" \
    --json "$upload/width.json" > /dev/null 2>&1
  calibrated=$(jq -er '.decision' "$upload/width.json" 2>/dev/null || echo M2)
  # Una calibración solo cuenta si sus dos ejecuciones son conformes (1 prueba, 0 omitidas, sin
  # fallos), con veredicto presente y aislamiento conforme. Si no, no es concluyente (M2) y la
  # ejecución del job deja de ser válida.
  for variant in unlimited limited; do
    require_verdict "$out/width-$variant" "P-WIDTH ${variant}" 0 || calibrated=M2
  done
  [[ "$width_isolation" == conforme ]] || calibrated=M2
  log "- calibración P-WIDTH: $(jq -r '"M1 confirmado=\(.m1_confirmed) · pico sin límite=\(.unlimited.cases_in_flight_peak) · con límite=\(.limited.cases_in_flight_peak) · \(.reason)"' "$upload/width.json" 2>/dev/null || echo 'sin datos')"
  if [[ "$mechanism" == auto ]]; then
    decision=$(echo "$calibrated" | tr 'MN' 'mn')
  elif [[ "$mechanism" == m1 && "$calibrated" != M1 ]]; then
    log "- m1 solicitado pero la calibración no lo confirma: se detiene el experimento"; incomplete=1; finish 1
  fi
fi
echo "$decision" > "$upload/mechanism.txt"
log "- mecanismo efectivo para C4: ${decision}"

# 3. Sondas (solo job 1), con su propio emulador y su propio límite.
if [[ "$job" == 1 ]] && fits $((LIMIT_PROBES + 120)) "sondas"; then
  dir="$out/probes"
  reset_simulator "$dir" || { log "- sondas: aislamiento del simulador NO conforme · NO VÁLIDO"; incomplete=1; }
  (
    export TEST_RUNNER_QSYM_INTEGRATION=1 TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
    export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60 TEST_RUNNER_QSYM_I20_TRACE=1 TEST_RUNNER_QSYM_I20_PROBE_RUN=1
    emulated "$dir" "$derived_probes" "$LIMIT_PROBES" QSymIntegrationTests/I20ProbeTests
  )
  rc=$(cat "$dir/rc.txt" 2>/dev/null || echo 99)
  bash "$here/verify-results.sh" --label probes --log-only --log "$dir/xcodebuild.log" \
    --expected-swift-tests 4 --expected-swift-suites 1 --out "$dir/verdict.json" >> "$summary" 2>&1
  log "- sondas rc=${rc}"
  [[ "$rc" == 0 ]] || { log "- sondas: rc=${rc} · NO VÁLIDO"; incomplete=1; }
  # Las sondas exigen estado 0: sus únicas expectativas son la limpieza confirmada y los recuentos.
  require_verdict "$dir" sondas 0
  grep -aE 'I20J .*"kind" *: *"probe' "$dir/xcodebuild.log" | sed -E 's/^.*I20J //' > "$dir/probes.jsonl" 2>/dev/null || true
  # OBS-A2L-04: limpieza confirmada en cada sonda y cancelación medida y clasificada.
  if ! python3 "$here/i20_report.py" probes "$dir/xcodebuild.log" --json "$dir/probes-validation.json" > /dev/null 2>&1; then
    echo "- sondas: $(jq -r '.problems | join("; ")' "$dir/probes-validation.json" 2>/dev/null || echo 'validación no disponible') · NO VÁLIDO" >> "$summary"
    incomplete=1
  fi
  publish "$dir" probes
  cp "$dir/probes.jsonl" "$dir/probes-validation.json" "$upload/probes/" 2>/dev/null || true
fi

# 4. Repeticiones C12/C4 de la batería de integración (65 pruebas, 12 suites).
n=0
for arm in $sequence; do
  n=$((n + 1))
  name="${n}-${arm}"
  dir="$out/reps/$name"
  fits $((LIMIT_REP + 120)) "repetición ${name}" || continue
  mkdir -p "$dir"
  isolation=conforme
  reset_simulator "$dir" || isolation=no_conforme
  (
    export TEST_RUNNER_QSYM_INTEGRATION=1 TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1
    export TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60 TEST_RUNNER_QSYM_I20_TRACE=1
    if [[ "$arm" == C4 ]]; then
      if [[ "$decision" == m1 ]]; then export TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=4
      else export TEST_RUNNER_QSYM_I20_SUITE_CONCURRENCY=4; fi
    fi
    emulated "$dir" "$derived" "$LIMIT_REP" QSymIntegrationTests
  )
  rc=$(cat "$dir/rc.txt" 2>/dev/null || echo 99)
  jq -n --arg arm "$arm" --arg mechanism "$decision" --arg rc "$rc" --arg isolation "$isolation" --argjson n "$n" \
    '{rep: $n, arm: $arm, mechanism: $mechanism, rc: $rc, isolation: $isolation}' > "$dir/rep.json"
  bash "$here/verify-results.sh" --label "$name" --expected-total 65 --xcresult "$dir/run.xcresult" \
    --log "$dir/xcodebuild.log" --expected-swift-tests 65 --expected-swift-suites 12 --out "$dir/verdict.json" >> "$summary" 2>&1
  python3 "$here/i20_report.py" rep "$dir/xcodebuild.log" --tests 65 --json "$dir/metrics.json" --md "$dir/metrics.md" > /dev/null
  [[ "$isolation" == conforme ]] || { log "- ${name}: aislamiento del simulador NO conforme · NO VÁLIDO"; incomplete=1; }
  [[ "$rc" == 124 || "$rc" == 30 || "$rc" == 31 || "$rc" == 99 ]] && { log "- ${name}: rc=${rc} (vigilante o aislamiento del emulador) · NO VÁLIDO"; incomplete=1; }
  # Brazos experimentales: los fallos de prueba (estado 10) son datos de investigación; la falta de
  # integridad (20) o de veredicto invalida la repetición.
  require_verdict "$dir" "$name" "0 10"
  publish "$dir" "reps/$name"
done

# 5. Integridad (solo job 1): las 308 pruebas, sin ninguna variable de I-20, como en la CI.
if [[ "$job" == 1 ]] && fits $((LIMIT_INTEGRITY + 120)) "integridad 308"; then
  dir="$out/integrity"
  reset_simulator "$dir" || { log "- integridad: aislamiento del simulador NO conforme · NO VÁLIDO"; incomplete=1; }
  (
    export TEST_RUNNER_QSYM_INTEGRATION=1 TEST_RUNNER_QSYM_EMULATOR_HOST=127.0.0.1 TEST_RUNNER_QSYM_OPERATION_TIMEOUT_SECONDS=60
    emulated "$dir" "$derived" "$LIMIT_INTEGRITY" ALL
  )
  # Control estricto (OBS-A2L-03): 308/300/61, 0 omitidas, 0 fallos y las fases 1d y 2 de test01a.
  bash "$here/verify-results.sh" --label integridad-308 --expected-total 308 --xcresult "$dir/run.xcresult" \
    --log "$dir/xcodebuild.log" --expected-swift-tests 300 --expected-swift-suites 61 --out "$dir/verdict.json" \
    --require-line "EVIDENCIA test01a tiempos · 1d código QR y verificación administrativa: [0-9]+ ms" \
    --require-line "EVIDENCIA test01a tiempos · 2 cierre y relanzamiento con restauración: [0-9]+ ms" \
    --require-line "Test Case '-\[QSymUITests\.QSymUITests test01a_CreateIdentityAndRelaunch\]' passed" >> "$summary" 2>&1
  rc=$(cat "$dir/rc.txt" 2>/dev/null || echo 99)
  [[ "$rc" == 0 ]] || { log "- integridad: rc=${rc} · NO VÁLIDO"; incomplete=1; }
  require_verdict "$dir" "integridad 308" 0
  publish "$dir" integrity
fi

# 6. Agregado por brazo: exactamente las 4 repeticiones previstas, en su orden, válidas.
if ! python3 "$here/i20_report.py" aggregate "$upload/reps" --job "$job" --json "$upload/aggregate.json" \
     --md "$upload/aggregate.md" > /dev/null 2>&1; then
  log "- agregado: experimento NO VÁLIDO"
  jq -r '.problems[]? | "  - " + .' "$upload/aggregate.json" >> "$summary" 2>/dev/null
  incomplete=1
fi
[[ -f "$upload/aggregate.md" ]] && { log ""; cat "$upload/aggregate.md" >> "$summary"; }

# 7. Recuento de ejecuciones: cada ejecución prevista debe existir con su veredicto (OBS-A2L-03).
expected_runs=()
[[ "$job" == 1 ]] && expected_runs+=(width-unlimited width-limited probes integrity)
n=0
for arm in $sequence; do n=$((n + 1)); expected_runs+=("reps/${n}-${arm}"); done
for run in "${expected_runs[@]}"; do
  [[ -f "$out/$run/verdict.json" ]] || { log "- ${run}: ejecución prevista sin veredicto · NO VÁLIDO"; incomplete=1; }
done
finish 0
