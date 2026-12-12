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
#   compcheck: valida el verificador de lo compilado en las 4 configuraciones y ejecuta QSymInfrastructureTests (sin emulador).
#   i8cmp: regresión de I-8 con la corrección y con la variante anterior (retirada síncrona), 5 + 5 alternadas.
#   i8acc: 30 repeticiones aisladas de accumulatedThreeHundred con la corrección de I-8.
# Cada repetición tiene un límite global (§17.1); al superarlo se guardan diagnósticos y cuenta como fallo.
# Registra TODAS las ejecuciones en build/ci/i3-<modo>/summary.txt, sin descartar ninguna, y la carga
# del equipo cada 5 s en load.txt. Nunca contacta proyectos reales (emulador demo-qsym).
set -uo pipefail
udid="${1:?UDID requerido}"
mode="${2:?modo requerido (base|r3x|r3cmp|i2|i6|i17s|i17c|i17b|compcheck|i8cmp|i8acc)}"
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
# R3/R4 deben estar en `base` (y `r3cmp`) y en ningún otro trabajo; el experimento R3X solo en `r3x` (y `r3cmp`).
# Corrección 1 (fase 4, error propio): la versión anterior buscaba el nombre visible de las suites
# con grep en el paquete y dio «no» también donde R3/R4/R3X se compilaron y se ejecutaron
# (falsos negativos en r3cmp y base, ejecución 48833534518).
# Corrección 2 (C5, error propio): la versión del commit 2023f23 buscaba el nombre de tipo en los
# símbolos sin traducir. Swift comprime las palabras repetidas del nombre (la palabra «Tests» de
# `TCPToggleProxyTests` se codifica como referencia al nombre del módulo QSymIntegrationTests), así
# que el texto literal no aparece: el control positivo falló en las 5 configuraciones (ejecución
# 48893519272) y la comprobación quedó invalidada, como debía. Ahora se leen los símbolos definidos
# (`nm -U`) de los binarios Mach-O del paquete, se traducen con `swift demangle` y se buscan los
# nombres de tipo cualificados por el módulo (`QSymIntegrationTests.<Suite>`), que con `#if` no
# existen si no se compilan.
# Controles:
#  - positivo: TCPToggleProxyTests se compila siempre; si no aparece, la comprobación no es válida;
#  - negativo: un nombre de tipo que no existe en el código no debe aparecer; si aparece, la búsqueda
#    no discrimina y la comprobación no es válida;
#  - traducción: debe haber símbolos traducidos del módulo; si no, la comprobación no es válida;
#  - además, en cada configuración las suites que no deben compilarse deben dar «no».
# Uso: check_compiled <configuración> <¿R3/R4? yes|no> <¿R3X? yes|no> [carpeta de compilación]
check_compiled() {
  local config="$1" want_load="$2" want_exp="$3" derived="${4:-build/DerivedData}" bundle symbols demangled bin suite want got ok=1 n
  local module="QSymIntegrationTests"
  bundle="$(find "$derived/Build/Products" -type d -name 'QSymIntegrationTests.xctest' 2>/dev/null | head -1)"
  symbols="$(mktemp)"; demangled="$(mktemp)"  # fuera de los artefactos: pueden ser grandes
  if [[ -n "$bundle" ]]; then
    while IFS= read -r bin; do
      file -b "$bin" | grep -q 'Mach-O' || continue
      echo "[${config}] binario examinado: ${bin#"$bundle"/}" >> "$out/summary.txt"
      nm -U "$bin" 2>/dev/null >> "$symbols" || true
    done < <(find "$bundle" -type f)
  fi
  if ! xcrun swift demangle < "$symbols" > "$demangled" 2>/dev/null; then
    echo "[${config}] swift demangle no se pudo ejecutar · comprobación no válida" | tee -a "$out/summary.txt"
    ok=0
  fi
  n=$(grep -cF "${module}." "$demangled" || true)
  if [[ "${n:-0}" -gt 0 ]]; then
    echo "[${config}] traducción de símbolos: ${n} símbolos del módulo ${module}" | tee -a "$out/summary.txt"
  else
    echo "[${config}] traducción de símbolos: ninguno del módulo ${module} · comprobación no válida" | tee -a "$out/summary.txt"
    ok=0
  fi
  if grep -qF "${module}.TCPToggleProxyTests" "$demangled"; then
    echo "[${config}] compilado (control positivo) «TCPToggleProxyTests»: yes (esperado: yes)" | tee -a "$out/summary.txt"
  else
    echo "[${config}] compilado (control positivo) «TCPToggleProxyTests»: no (esperado: yes) · comprobación no válida" | tee -a "$out/summary.txt"
    ok=0
  fi
  if grep -qF "${module}.I3SuiteInexistenteControlNegativo" "$demangled"; then
    echo "[${config}] compilado (control negativo) «I3SuiteInexistenteControlNegativo»: yes (esperado: no) · comprobación no válida" | tee -a "$out/summary.txt"
    ok=0
  else
    echo "[${config}] compilado (control negativo) «I3SuiteInexistenteControlNegativo»: no (esperado: no)" | tee -a "$out/summary.txt"
  fi
  for suite in TCPToggleProxyR3Tests TCPToggleProxyR4Tests I3ConcurrencyExperiment; do
    want=$want_load; [[ "$suite" == I3Concurrency* ]] && want=$want_exp
    got=no; grep -qF "${module}.${suite}" "$demangled" && got=yes
    echo "[${config}] compilado «${suite}»: ${got} (esperado: ${want})" | tee -a "$out/summary.txt"
    [[ "$got" == "$want" ]] || ok=0
  done
  rm -f "$symbols" "$demangled"
  if [[ -z "$bundle" || $ok -ne 1 ]]; then
    echo "compilación-${config} rc=97 · el paquete de pruebas no contiene exactamente lo esperado: cuenta como fallo" | tee -a "$out/summary.txt"
  else
    echo "[${config}] comprobación de lo compilado conforme" | tee -a "$out/summary.txt"
  fi
}

case "$mode" in
  base)  check_compiled base yes no ;;
  r3x)   check_compiled r3x no yes ;;
  r3cmp) check_compiled r3cmp yes yes ;;
  *)     check_compiled "$mode" no no ;;
esac

# compcheck: valida el verificador en las otras tres configuraciones (R3/R4, R3X, ambas), cada una
# compilada en el mismo equipo; la configuración normal ya se comprobó arriba.
if [[ "$mode" == compcheck ]]; then
  for config in carga experimento ambas; do
    case "$config" in
      carga)       flags='SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_LOAD_TESTS'; wl=yes; we=no ;;
      experimento) flags='SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_EXPERIMENT'; wl=no; we=yes ;;
      ambas)       flags='SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_I3_LOAD_TESTS QSYM_I3_EXPERIMENT'; wl=yes; we=yes ;;
    esac
    SECONDS=0
    xcodebuild build-for-testing "${common[@]}" "$flags" >"$out/build-${config}.log" 2>&1
    rc=$?
    echo "build-for-testing-${config} rc=$rc ${SECONDS}s" | tee -a "$out/summary.txt"
    [[ $rc -eq 0 ]] && check_compiled "$config" "$wl" "$we"
  done
  # Se vuelve a la compilación normal para la ejecución de las pruebas unitarias.
  SECONDS=0
  xcodebuild build-for-testing "${common[@]}" >"$out/build-normal-final.log" 2>&1
  rc=$?
  echo "build-for-testing-normal-final rc=$rc ${SECONDS}s" | tee -a "$out/summary.txt"
  [[ $rc -eq 0 ]] && check_compiled normal-final no no
fi

# Variante anterior (control) de una corrección de I-8, en una carpeta de compilación aparte:
# se sustituye un archivo de producción por su versión anterior a la corrección, se compila en
# build/DerivedData-anterior y se restaura el archivo, comprobando que vuelve a ser idéntico al del commit.
#  - i8cmp : `FirestoreMessageRepository.swift` de d2d302b (retirada síncrona en `onTermination`) más la
#            definición de `LiveListenerLifecycle`, que esa versión no usa pero que las pruebas necesitan.
#  - i8lista: `FirestoreConversationRepository.swift` de aadc50a (retirada síncrona en `onTermination`);
#            `LiveListenerLifecycle` sigue definido en el otro archivo, que no cambia.
# Uso: prepare_anterior <archivo> <commit anterior> <¿añadir LiveListenerLifecycle? yes|no>
prepare_anterior() {
  local repo_file="$1" pre_fix="$2" append="$3" backup shape_ok=1
  backup="$(mktemp)"
  cp "$repo_file" "$backup"
  git fetch --no-tags --depth=1 origin "$pre_fix" >"$out/fetch-anterior.log" 2>&1
  if git show "${pre_fix}:${repo_file}" > "$repo_file" 2>>"$out/fetch-anterior.log"; then
    if [[ "$append" == yes ]]; then
      echo >> "$repo_file"
      sed -n '/^\/\/\/ I-8 · Ciclo de vida de una escucha en vivo/,$p' "$backup" >> "$repo_file"
      grep -qF 'final class LiveListenerLifecycle' "$repo_file" || shape_ok=0
    fi
    grep -qF 'continuation.onTermination = { _ in box.registration.remove() }' "$repo_file" || shape_ok=0
    grep -qF 'lifecycle.attach' "$repo_file" && shape_ok=0
    if [[ $shape_ok -eq 1 ]]; then
      echo "variante anterior preparada: ${repo_file##*/} de ${pre_fix:0:7} (retirada síncrona en onTermination)$([[ "$append" == yes ]] && echo ' + definición de LiveListenerLifecycle sin usar')" | tee -a "$out/summary.txt"
      SECONDS=0
      xcodebuild build-for-testing -project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData-anterior \
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
        -destination "platform=iOS Simulator,id=$udid" >"$out/build-anterior.log" 2>&1
      rc=$?
      echo "build-for-testing-anterior rc=$rc ${SECONDS}s" | tee -a "$out/summary.txt"
      [[ $rc -eq 0 ]] && check_compiled anterior no no build/DerivedData-anterior
    else
      echo "variante-anterior rc=92 · la variante anterior no tiene la forma esperada: cuenta como fallo" | tee -a "$out/summary.txt"
    fi
  else
    echo "variante-anterior rc=92 · no se pudo obtener el archivo de ${pre_fix:0:7} (ver fetch-anterior.log): cuenta como fallo" | tee -a "$out/summary.txt"
  fi
  cp "$backup" "$repo_file"; rm -f "$backup"
  if git diff --quiet -- "$repo_file"; then
    echo "archivo restaurado: idéntico al del commit" | tee -a "$out/summary.txt"
  else
    echo "restauración rc=92 · el archivo no quedó idéntico al del commit: cuenta como fallo" | tee -a "$out/summary.txt"
  fi
}

case "$mode" in
  i8cmp)   prepare_anterior Packages/QSymKit/Sources/QSymInfrastructure/Firebase/FirestoreMessageRepository.swift \
             d2d302b25e9fb598bb3dec646eb55026118b8d8d yes ;;
  i8lista) prepare_anterior Packages/QSymKit/Sources/QSymInfrastructure/Firebase/FirestoreConversationRepository.swift \
             aadc50aee42da8f1aa40e6aa75e7034f31359ee2 no ;;
esac


# i6cmp (§20): hipótesis de I-6 · las pruebas de modelo de I-8 de 5a2fcb6 bloquean hilos del pool
# cooperativo (semáforos y `queue.sync {}`, hasta 5 s) mientras corren las del motor. La variante
# «bloqueante» es exactamente LiveListenerLifecycleTests.swift de 5a2fcb6; la normal, la de este commit
# (mismo número de pruebas y mismas comprobaciones, sin bloquear el pool). Todo lo demás es idéntico.
if [[ "$mode" == i6cmp ]]; then
  test_file="Packages/QSymKit/Tests/QSymInfrastructureTests/LiveListenerLifecycleTests.swift"
  blocking="5a2fcb68f2ef83f80464d02b48dc6ba8d97bd712"
  backup="$(mktemp)"
  cp "$test_file" "$backup"
  git fetch --no-tags --depth=1 origin "$blocking" >"$out/fetch-anterior.log" 2>&1
  if git show "${blocking}:${test_file}" > "$test_file" 2>>"$out/fetch-anterior.log"; then
    if grep -qF 'queue.sync {}' "$test_file" && grep -qF 'finished.wait()' "$test_file" && ! grep -qF 'lockOrderScenarioBlocking' "$test_file"; then
      echo "variante bloqueante preparada: LiveListenerLifecycleTests.swift de ${blocking:0:7}" | tee -a "$out/summary.txt"
      SECONDS=0
      xcodebuild build-for-testing -project QSym.xcodeproj -scheme QSym -derivedDataPath build/DerivedData-anterior \
        -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
        -destination "platform=iOS Simulator,id=$udid" >"$out/build-anterior.log" 2>&1
      rc=$?
      echo "build-for-testing-anterior rc=$rc ${SECONDS}s" | tee -a "$out/summary.txt"
      [[ $rc -eq 0 ]] && check_compiled anterior no no build/DerivedData-anterior
    else
      echo "variante-anterior rc=92 · la variante bloqueante no tiene la forma esperada: cuenta como fallo" | tee -a "$out/summary.txt"
    fi
  else
    echo "variante-anterior rc=92 · no se pudo obtener el archivo de ${blocking:0:7} (ver fetch-anterior.log): cuenta como fallo" | tee -a "$out/summary.txt"
  fi
  cp "$backup" "$test_file"; rm -f "$backup"
  if git diff --quiet -- "$test_file"; then
    echo "archivo restaurado: idéntico al del commit" | tee -a "$out/summary.txt"
  else
    echo "restauración rc=92 · el archivo no quedó idéntico al del commit: cuenta como fallo" | tee -a "$out/summary.txt"
  fi
fi
if [[ "$mode" == i6 || "$mode" == i6cmp || "$mode" == compcheck ]]; then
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
