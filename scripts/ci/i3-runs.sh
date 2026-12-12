#!/usr/bin/env bash
# Se ejecuta desde i3-investigation.sh (dentro de «firebase emulators:exec» salvo en el modo i6).
# Sin set -e: cada ejecución se registra, falle o no, y todas se ejecutan.
#
# Límite global por repetición (docs/I3-COMPARATIVE-001-C5.md §17.1): solo acota cuánto puede durar
# una repetición completa (xcodebuild); no cambia ningún plazo interno de las pruebas ni reintenta.
# Una repetición que lo supera se registra como fallo «COLGADA» (rc=124) tras guardar diagnósticos.
set -uo pipefail
out="${I3_OUT:?}"; udid="${I3_UDID:?}"; mode="${I3_MODE:?}"
# La carpeta de compilación se elige en cada ejecución (I3_DERIVED): i8cmp compara dos compilaciones.
common=(-project QSym.xcodeproj -scheme QSym
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile
        -destination "platform=iOS Simulator,id=$udid")
host_bundle="com.lfaz.qsym.integration-host"
# Límites (s), justificados en §17.1: 1800 para una suite o prueba; 2400 para todos los objetivos.
LIMIT_SINGLE="${I3_LIMIT_SINGLE:-1800}"
LIMIT_FULL="${I3_LIMIT_FULL:-2400}"
# Presupuesto del trabajo: fijado por i3-investigation.sh (225 min; el trabajo tiene 240).
deadline="${I3_DEADLINE:?}"
selection_ok=0
control_reproduced=0

now() { date +%s; }

# Diagnósticos de una repetición colgada o sin liberar, ANTES de terminar nada.
diagnose() {
  local label="$1" d="$out/$1.diag.txt" p n=0
  {
    echo "== diagnóstico de ${label} · $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "-- procesos (xcodebuild, pruebas, simulador, emulador)"
    ps -axo pid,ppid,etime,pcpu,rss,state,command | grep -E 'xcodebuild|xctest|QSym|launchd_sim|java|firebase' | grep -v grep | cut -c1-300
    for p in $(pgrep -f 'QSymIntegrationHost|/xctest' 2>/dev/null); do
      n=$((n + 1)); [[ $n -gt 6 ]] && break
      echo "-- sample del proceso ${p} (5 s): pilas de todos los hilos"
      sample "$p" 5 2>&1 | head -600
      echo "-- sockets del proceso ${p}"
      lsof -nP -a -p "$p" -i 2>&1 | head -120
    done
    echo "-- listeners TCP del equipo"
    lsof -nP -iTCP -sTCP:LISTEN 2>&1 | head -80
    echo "-- conexiones con el emulador (9099 Auth, 8080 Firestore)"
    lsof -nP -iTCP:9099 -iTCP:8080 2>&1 | head -120
    echo "-- registro unificado del simulador (últimos 10 min, procesos de prueba)"
    xcrun simctl spawn "$udid" log show --last 10m --style compact \
      --predicate 'process CONTAINS "QSym" OR process == "xctest"' 2>&1 | tail -400
  } > "$d" 2>&1
  [[ -f firestore-debug.log ]] && tail -3000 firestore-debug.log > "$out/$1.firestore-debug.txt" 2>/dev/null
  return 0
}

# Termina la repetición: xcodebuild y la app anfitriona de pruebas.
terminate() {
  local xpid="$1" i
  kill -TERM "$xpid" 2>/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do kill -0 "$xpid" 2>/dev/null || break; sleep 5; done
  kill -KILL "$xpid" 2>/dev/null
  xcrun simctl terminate "$udid" "$host_bundle" >/dev/null 2>&1
  pkill -KILL -f 'QSymIntegrationHost' 2>/dev/null
  return 0
}

# Liberación antes de la siguiente repetición: ningún proceso de prueba vivo, ningún listener suyo
# y ninguna conexión de cliente con el emulador (las instancias del SDK viven en ese proceso).
released() {
  local label="$1" waited=0 procs listen conns
  while :; do
    procs=$(pgrep -f 'QSymIntegrationHost.app/QSymIntegrationHost|/xctest' 2>/dev/null | wc -l | tr -d ' ')
    listen=$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 && ($1 ~ /^QSym/ || $1 == "xctest")' | wc -l | tr -d ' ')
    conns=$(lsof -nP -iTCP:9099 -iTCP:8080 -sTCP:ESTABLISHED 2>/dev/null | awk 'NR > 1 && $1 != "java" && $1 != "node"' | wc -l | tr -d ' ')
    [[ "$procs" == 0 && "$listen" == 0 && "$conns" == 0 ]] && break
    [[ $waited -ge 30 ]] && break
    sleep 2; waited=$((waited + 2))
  done
  echo "    liberación: procesos de prueba=${procs} listeners de prueba=${listen} conexiones con el emulador=${conns} (espera ${waited} s)" | tee -a "$out/summary.txt"
  if [[ "$procs" != 0 || "$listen" != 0 || "$conns" != 0 ]]; then
    diagnose "${label}-liberacion"
    pkill -KILL -f 'QSymIntegrationHost' 2>/dev/null
    xcrun simctl terminate "$udid" "$host_bundle" >/dev/null 2>&1
    return 1
  fi
  return 0
}

# run etiqueta objetivo [evidencias] [pruebas exigidas] [clase de límite]
#   objetivo: Objetivo[/Suite[/prueba()]] o «-» para todos los objetivos (como la CI normal).
#   evidencias: líneas obligatorias separadas por «|»; si falta alguna, rc=99.
#   pruebas exigidas: número exacto (rc=98 si no consta) o «*» (cualquiera, pero 0 omitidas).
#   clase de límite: single (por defecto) o full; «control» (límite single) es la variante anterior
#   de i8cmp: se espera que falle, su resultado se registra como rc_control y su veredicto aparte.
run() {
  local label="$1" only="$2" required="${3:-}" expected="${4:-}" kind="${5:-single}"
  local start=$SECONDS rc load limit remaining xpid hung=0 sel=() derived="${I3_DERIVED:-build/DerivedData}"
  selection_ok=0
  limit=$LIMIT_SINGLE; [[ "$kind" == full ]] && limit=$LIMIT_FULL
  remaining=$(( deadline - $(now) - 300 ))
  if [[ $remaining -lt 600 ]]; then
    echo "$label rc=93 0s · NO EJECUTADA: presupuesto del trabajo agotado; cuenta como fallo (incompleta)" | tee -a "$out/summary.txt"
    return 0
  fi
  [[ $remaining -lt $limit ]] && limit=$remaining
  [[ "$only" != "-" ]] && sel=(-only-testing:"$only")
  load="$(sysctl -n vm.loadavg)"
  xcodebuild test-without-building "${common[@]}" -derivedDataPath "$derived" -resultBundlePath "$out/$label.xcresult" \
    ${sel[@]+"${sel[@]}"} >"$out/$label.log" 2>&1 &
  xpid=$!
  while kill -0 "$xpid" 2>/dev/null; do
    if [[ $((SECONDS - start)) -ge $limit ]]; then hung=1; break; fi
    sleep 5
  done
  if [[ $hung -eq 1 ]]; then
    diagnose "$label"
    terminate "$xpid"
  fi
  wait "$xpid"; rc=$?
  if [[ $hung -eq 1 ]]; then
    rc=124
    echo "${label}: COLGADA: superó el límite por repetición (${limit} s); diagnósticos en ${label}.diag.txt; cuenta como fallo" | tee -a "$out/summary.txt"
  fi
  # Evidencias obligatorias: una prueba que no llegó a ejecutarse nunca cuenta como éxito.
  local missing="" item
  if [[ -n "$required" ]]; then
    local IFS='|'
    for item in $required; do grep -aqF "$item" "$out/$label.log" || missing="${missing}«${item}» "; done
    unset IFS
  fi
  if [[ -n "$missing" ]]; then
    [[ $rc -eq 0 ]] && rc=99
    echo "${label}: NO SE EJECUTÓ (falta ${missing}): cuenta como fallo" | tee -a "$out/summary.txt"
  fi
  # Ejecución verificada: número de pruebas y ninguna omitida, según el registro y el .xcresult.
  if [[ -n "$expected" ]]; then
    local ran skipped_log summary x_total x_skipped ok=1
    ran=$(grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')
    skipped_log=$(grep -acE '(➜|↳).* skipped' "$out/$label.log" || true)
    summary=$(xcrun xcresulttool get test-results summary --path "$out/$label.xcresult" 2>/dev/null || true)
    x_total=$(printf '%s' "$summary" | jq -r '.totalTestCount // empty' 2>/dev/null || true)
    x_skipped=$(printf '%s' "$summary" | jq -r '.skippedTests // empty' 2>/dev/null || true)
    if [[ "$expected" == "*" ]]; then
      [[ -n "${x_total:-}" && "${x_total:-0}" -gt 0 ]] || ok=0
    else
      [[ "${ran:-}" == "$expected" && "${x_total:-}" == "$expected" ]] || ok=0
    fi
    [[ "$skipped_log" == "0" && "${x_skipped:-}" == "0" ]] || ok=0
    [[ -n "$missing" ]] && ok=0
    echo "${label} · ejecución verificada: registro pruebas=${ran:-?} omitidas=${skipped_log} · xcresult total=${x_total:-?} omitidas=${x_skipped:-?} (exigido: ${expected} ejecutada(s), 0 omitidas) · $([[ $ok -eq 1 ]] && echo conforme || echo NO CONFORME)" | tee -a "$out/summary.txt"
    if [[ $ok -eq 1 ]]; then
      selection_ok=1
    else
      [[ $rc -eq 0 ]] && rc=98
      echo "${label}: NO CONSTA SU EJECUCIÓN COMPLETA: cuenta como fallo" | tee -a "$out/summary.txt"
    fi
  fi
  if ! released "$label"; then
    echo "${label}: SIN LIBERAR antes de la siguiente repetición: cuenta como fallo" | tee -a "$out/summary.txt"
    if [[ "$kind" == control ]]; then
      echo "${label}-liberación rc=96 · sin liberar tras la variante de control: cuenta como fallo" | tee -a "$out/summary.txt"
    else
      [[ $rc -eq 0 ]] && rc=96
    fi
  fi
  # Variante de control (i8cmp): se espera el bloqueo; colgarse sin abortar sí cuenta como fallo.
  if [[ "$kind" == control && $hung -eq 1 ]]; then
    echo "${label}-colgada rc=124 · la variante de control se colgó sin que actuara el vigilante de la prueba: cuenta como fallo" | tee -a "$out/summary.txt"
  fi

  local issues tests zero retries goaway streams token
  issues=$(grep -ac '✘ Test .* recorded an issue' "$out/$label.log" || true)
  tests=$(grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) tests?.*/\1/')
  zero=$(grep -ac '127\.0\.0\.1:0[ /]' "$out/$label.log" || true)
  retries=$(grep -ac 'EVIDENCIA I-3 peer · reintento' "$out/$label.log" || true)
  # I-8: GOAWAY del emulador, flujos de Firestore cortados y renovaciones de token rechazadas.
  goaway=$(grep -ac 'too_many_pings' "$out/$label.log" || true)
  streams=$(grep -ac 'Stream removed' "$out/$label.log" || true)
  token=$(grep -aE 'securetoken.googleapis.com' "$out/$label.log" | grep -ac 'NSErrorFailingURLStringKey' || true)
  local key=rc
  [[ "$kind" == control ]] && key=rc_control
  echo "$label ${key}=$rc $((SECONDS - start))s límite=${limit}s pruebas=${tests:-?} incidencias=$issues puerto0=$zero reintentos_peer=$retries goaway=$goaway flujos_cortados=$streams token_rechazado=$token · loadavg antes: $load" | tee -a "$out/summary.txt"
  grep -aE '(✔|✘) Test run with [0-9]+ tests?' "$out/$label.log" | tail -1 | sed 's/^/    /' | cut -c1-200 | tee -a "$out/summary.txt"
  grep -a '✘ Test .* recorded an issue' "$out/$label.log" | sed 's/^/    /' | cut -c1-300 | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA I-3 (R[0-9]|R3X|peer|proxy · (startListener|reapertura FALLIDA|creación rechazada|listener falló|Infraestructura)).*' "$out/$label.log" \
    | grep -avE 'startListener devuelve tras [0-9]{1,3} ms · listo=true' | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  # «listo en» = reanudación de la tarea; «señal .ready en» = llegada de .ready a la cola de red.
  local lat sig reopen srv
  lat=$(grep -aoE '(startListener devuelve tras|listo en) [0-9]+ ms' "$out/$label.log" | grep -oE '[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$lat" && "$mode" != r3x && "$mode" != r3cmp ]] && echo "    latencias_listo_ms: $lat" | tee -a "$out/summary.txt"
  sig=$(grep -aoE 'señal \.ready en -?[0-9]+ ms' "$out/$label.log" | grep -oE -- '-?[0-9]+' | sort -n | tr '\n' ' ')
  [[ -n "$sig" && "$mode" != r3x && "$mode" != r3cmp ]] && echo "    señal_ready_ms: $sig" | tee -a "$out/summary.txt"
  reopen=$(grep -aoE 'reapertura · puerto=[0-9]+ (intento|intentos)=[0-9]+' "$out/$label.log" | grep -oE '[0-9]+$' | sort -n | uniq -c | awk '{printf "%s×%s ", $1, $2}')
  [[ -n "$reopen" ]] && echo "    reaperturas (veces×intentos): $reopen" | tee -a "$out/summary.txt"
  # I-2: duración de cada transacción real contra el emulador y checkpoints de la prueba.
  srv=$(grep -aoE 'llamada [0-9]+ · servidor · (fin correcto|error) en [0-9]+ ms' "$out/$label.log" | sed -E 's/llamada ([0-9]+) · servidor · (fin correcto|error) en ([0-9]+) ms/\1:\3\2/; s/fin correcto//; s/error/(error)/' | tr '\n' ' ')
  [[ -n "$srv" ]] && echo "    I-2 servidor (llamada:ms): $srv" | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA I-2 t=[0-9]+ ms · (ambos enviados|recibo tardío|cinco llamadas|segundo enviado).*' "$out/$label.log" | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  # I-8, I-1/I-7 e I-6: errores por llamada, resúmenes de fin de prueba y estados de las pruebas de I-6.
  grep -aoE 'EVIDENCIA (I-8|I-17 [a-z]+) t=[0-9]+ ms utc=[^ ]+ · .* · ERROR .*' "$out/$label.log" | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA (I-8|I-17 [a-z]+) · fin de la prueba · .*' "$out/$label.log" | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  grep -aoE 'EVIDENCIA I-6 t=[0-9]+ ms · [^·]+ · (waitUntilIdle|aplicado|descartado|fin) .*' "$out/$label.log" | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  # I-6 · clasificación final de cada prueba instrumentada (intento adicional / documento duplicado / sale de sent).
  grep -aoE 'EVIDENCIA I-6 t=[0-9]+ ms · .* · clasificación · intento adicional=.*' "$out/$label.log" | sed 's/^/    /' | cut -c1-500 | tee -a "$out/summary.txt"
  # I-8 (regresión) e I-9: resumen, bloqueo detectado y detalle de llamadas cuando falla.
  grep -aoE 'EVIDENCIA (I-8 regresión|I-9) · .*' "$out/$label.log" | sed 's/^/    /' | cut -c1-400 | tee -a "$out/summary.txt"
  if [[ "$kind" == control ]]; then
    if grep -aqE 'EVIDENCIA I-8 regresión( · lista)? · BLOQUEO' "$out/$label.log"; then
      control_reproduced=$((control_reproduced + 1))
      echo "${label} · control: bloqueo reproducido con la variante anterior (esperado) · rc del proceso=$rc" | tee -a "$out/summary.txt"
    else
      echo "${label} · control: bloqueo NO reproducido · rc del proceso=$rc" | tee -a "$out/summary.txt"
    fi
  fi
  return 0
}

# Una batería de pruebas individuales empieza solo si la primera repetición demuestra que la
# selección es efectiva (exactamente 1 prueba ejecutada, 0 omitidas, su evidencia presente).
battery_single() { # prefijo objetivo evidencia repeticiones
  local prefix="$1" only="$2" evidence="$3" total="$4" i
  run "${prefix}-1" "$only" "$evidence" 1
  if [[ $selection_ok -ne 1 ]]; then
    echo "${prefix}: SELECCIÓN NO VERIFICADA en la 1.ª repetición; la batería no se ejecuta" | tee -a "$out/summary.txt"
    echo "${prefix}-bateria rc=95 0s · NO EJECUTADA: selección individual no verificada; cuenta como fallo" | tee -a "$out/summary.txt"
    return 0
  fi
  echo "${prefix}: selección individual verificada en la 1.ª repetición" | tee -a "$out/summary.txt"
  for i in $(seq 2 "$total"); do run "${prefix}-${i}" "$only" "$evidence" 1; done
}

case "$mode" in
  base)
    # R1, R1b, R2, R5, R6 (dentro de R1) y R7: suite normal.
    run R QSymIntegrationTests/TCPToggleProxyTests "EVIDENCIA I-3 R7"
    # R3 y R4: solo compiladas en este trabajo (opción A); aisladas, una tras otra, cada una en su
    # propio proceso. Obligatorias: evidencia de cierre y exactamente 1 prueba ejecutada, 0 omitidas.
    # R3: 5 repeticiones (plan de recuperación §3), 200 creaciones y límite de 5 s en cada una.
    export TEST_RUNNER_QSYM_I3_EXPERIMENT=1
    for i in 1 2 3 4 5; do
      run "R3-$i" QSymIntegrationTests/TCPToggleProxyR3Tests "EVIDENCIA I-3 R3 · cierre" 1
    done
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
        run "r3x-${code}-${n}" QSymIntegrationTests/I3ConcurrencyExperiment "EVIDENCIA I-3 R3X · ${code} · simultaneidad=${n} · resumen registrado" 1
      done
      tmp=$first; first=$second; second=$tmp
    done
    unset TEST_RUNNER_QSYM_I3_R3X
    ;;
  r3cmp)
    # §14.5.3: R3 (sin cambios) frente a R3X corregido-200, 5 + 5 en el mismo equipo y en el mismo
    # trabajo, alternando cuál va primero en cada par.
    for i in 1 2 3 4 5; do
      if [[ $((i % 2)) -eq 1 ]]; then order="R3 R3X"; else order="R3X R3"; fi
      for v in $order; do
        if [[ "$v" == R3 ]]; then
          export TEST_RUNNER_QSYM_I3_EXPERIMENT=1
          run "r3-${i}" QSymIntegrationTests/TCPToggleProxyR3Tests "EVIDENCIA I-3 R3 · cierre" 1
          unset TEST_RUNNER_QSYM_I3_EXPERIMENT
        else
          export TEST_RUNNER_QSYM_I3_R3X="corregido:200"
          run "r3x200-${i}" QSymIntegrationTests/I3ConcurrencyExperiment "EVIDENCIA I-3 R3X · corregido · simultaneidad=200 · resumen registrado" 1
          unset TEST_RUNNER_QSYM_I3_R3X
        fi
      done
    done
    ;;
  i2)
    # 30 repeticiones de la suite de persistencia (I-2 y, en la misma suite, I-8).
    for i in $(seq 1 30); do
      run "i2-$i" QSymIntegrationTests/PersistenceIntegrationTests "EVIDENCIA I-2 t=|EVIDENCIA I-8 t=" 5
    done
    ;;
  i6)
    # 30 repeticiones del objetivo completo, en las mismas condiciones en que apareció I-6.
    for i in $(seq 1 30); do
      run "i6-$i" QSymInfrastructureTests "EVIDENCIA I-6 t=" 111  # 94 + 7 del ciclo de vida de I-8 (§19) + 7 deterministas de I-6 (§20) + 3 de I-9 (D1–D3, §22); §21: las 3 originales con temporizador manual (mismo número)
    done
    ;;
  i6cmp)
    # §20 · hipótesis de I-6: QSymInfrastructureTests completo (111 pruebas desde §22), 12 veces con las pruebas
    # de modelo de I-8 que no bloquean el pool («nobloq», este commit) y 12 con las de 5a2fcb6
    # («bloq»), alternando cuál va primero. Cada fallo cuenta como fallo en ambas variantes.
    export I3_DERIVED=build/DerivedData; run "i6-nobloq-1" QSymInfrastructureTests "EVIDENCIA I-6 t=" 111
    export I3_DERIVED=build/DerivedData-anterior; run "i6-bloq-1" QSymInfrastructureTests "EVIDENCIA I-6 t=" 111
    for i in $(seq 2 12); do
      if [[ $((i % 2)) -eq 0 ]]; then order="bloq nobloq"; else order="nobloq bloq"; fi
      for v in $order; do
        if [[ "$v" == nobloq ]]; then export I3_DERIVED=build/DerivedData; else export I3_DERIVED=build/DerivedData-anterior; fi
        run "i6-$v-$i" QSymInfrastructureTests "EVIDENCIA I-6 t=" 111
      done
    done
    for v in nobloq bloq; do
      bad=$(grep -cE "^i6-$v-[0-9]+ rc=[1-9]" "$out/summary.txt" || true)
      echo "i6cmp: variante $v · ejecuciones con fallo ${bad} de 12" | tee -a "$out/summary.txt"
    done
    ;;
  i17s)
    battery_single i17s "QSymIntegrationTests/SecurityIsolationIntegrationTests/identitySwitchInSameInstance()" "EVIDENCIA I-17 cambio t=" 30
    ;;
  i17c)
    battery_single i17c "QSymIntegrationTests/PersistenceIntegrationTests/cacheIsolation()" "EVIDENCIA I-17 aislamiento t=" 30
    ;;
  i17b)
    # Todos los objetivos, como la CI normal (sin -only-testing), 10 veces.
    for i in $(seq 1 10); do
      run "i17b-$i" - "EVIDENCIA I-17 cambio t=|EVIDENCIA I-17 aislamiento t=" "*" full
    done
    ;;
  compcheck)
    # Sin emulador: una ejecución de QSymInfrastructureTests (94 pruebas previas + 7 del ciclo de vida
    # de I-8) para verificar las pruebas unitarias nuevas y la línea de I-9.
    run unitarias QSymInfrastructureTests "EVIDENCIA I-9 · llamadas" 111
    ;;
  i8cmp|i8lista)
    # Regresión de una corrección de I-8 con la corrección y con su variante anterior (retirada
    # síncrona), en el mismo equipo, alternando cuál va primero. La 1.ª ejecución corregida verifica
    # la selección individual; si no es conforme, no se ejecuta nada más.
    #  - i8cmp  (§19): mensajes, cancelDuringDelivery de LiveCancellationIntegrationTests, 5 + 5;
    #  - i8lista (§20): lista de conversaciones, ConversationListCancellationIntegrationTests, 3 + 3.
    if [[ "$mode" == i8cmp ]]; then
      only="QSymIntegrationTests/LiveCancellationIntegrationTests/cancelDuringDelivery()"
      evidence="EVIDENCIA I-8 regresión · resumen"; prefix=i8; reps=5
    else
      only="QSymIntegrationTests/ConversationListCancellationIntegrationTests/cancelDuringDelivery()"
      evidence="EVIDENCIA I-8 regresión · lista · resumen"; prefix=i8lista; reps=3
    fi
    export I3_DERIVED=build/DerivedData; run "${prefix}-corregido-1" "$only" "$evidence" 1
    if [[ $selection_ok -ne 1 ]]; then
      echo "${mode}-bateria rc=95 0s · NO EJECUTADA: selección individual no verificada; cuenta como fallo" | tee -a "$out/summary.txt"
    else
      echo "${mode}: selección individual verificada en la 1.ª repetición" | tee -a "$out/summary.txt"
      export I3_DERIVED=build/DerivedData-anterior; run "${prefix}-anterior-1" "$only" "" "" control
      for i in $(seq 2 "$reps"); do
        if [[ $((i % 2)) -eq 0 ]]; then order="anterior corregido"; else order="corregido anterior"; fi
        for v in $order; do
          if [[ "$v" == corregido ]]; then
            export I3_DERIVED=build/DerivedData; run "${prefix}-corregido-$i" "$only" "$evidence" 1
          else
            export I3_DERIVED=build/DerivedData-anterior; run "${prefix}-anterior-$i" "$only" "" "" control
          fi
        done
      done
      echo "${mode}: variante anterior con bloqueo reproducido en ${control_reproduced} de ${reps}" | tee -a "$out/summary.txt"
      if [[ $control_reproduced -eq 0 ]]; then
        echo "${prefix}-control rc=94 · la variante anterior no se bloqueó en ninguna repetición: la prueba no demuestra que discrimine; cuenta como fallo" | tee -a "$out/summary.txt"
      fi
    fi
    ;;
  i8acc)
    # §19: accumulatedThreeHundred con la corrección, 30 repeticiones aisladas (selección verificada).
    battery_single i8acc "QSymIntegrationTests/PersistenceIntegrationTests/accumulatedThreeHundred()" "EVIDENCIA I-8 · fin de la prueba" 30
    ;;
  *) echo "modo desconocido: $mode" >&2; exit 2 ;;
esac
