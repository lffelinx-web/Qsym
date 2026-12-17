#!/bin/bash
# CM-005B · Solo compila las pruebas, con y sin la condición experimental. No ejecuta pruebas, ni la app, ni emuladores.
# Uso: cm005-build.sh <UDID>      (variable: CM005_BUDGET_SECONDS, para las dos compilaciones)
# Comprueba por símbolos que el experimento está SOLO en la compilación experimental. Compatible con Bash 3.2.
# Los registros no pasan a la consola: allí solo llegan mensajes fijos y archivos que superaron la revisión de privacidad.
# Salida: 0 COMPILA · 20 NO COMPILA o comprobación no válida · 30 detenido por presupuesto
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); source "$here/cm005-lib.sh"
udid="${1:?UDID requerido}"; budget="${CM005_BUDGET_SECONDS:?}"; out=build/ci/cm005b-privado; public=build/ci/cm005b
if [[ -e "$out" || -e "$public" ]]; then echo "ERROR: ya hubo una ejecución; no se admiten repeticiones"; exit 20; fi
mkdir -p "$out" "$public" build/simbolos-cm005 || exit 20
quiet "$out/interno.log"; SECONDS=0; say "Compilando dos veces; los registros se publican como artefactos tras su revisión."
verdict() {
  local class="$1" code="$2" f
  "$here/cm005-privacy.sh" "$out" "$public" > "$public/privacidad.txt"
  if [[ $? -eq 2 ]]; then class="NO VALIDO (privacidad)"; code=20; fi
  { echo "compilacion=${class}"; echo "duracion_s=${SECONDS}"; } > "$public/resultado.txt"
  for f in errores simbolos avisos privacidad resultado; do show "$f.txt"; done
  exit "$code"; }

build() { # nombre [ajuste]
  local name="$1"; shift
  xcodebuild build-for-testing -project QSym.xcodeproj -scheme QSym -derivedDataPath "build/DerivedData-cm005b-$name" \
    -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile -destination "platform=iOS Simulator,id=$udid" ${1+"$@"} > "$out/$name.log" 2>&1; }
both() { build normal && build experimental 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) QSYM_CM005_EXPERIMENT'; }
supervise "$budget" both; rc=$?
[[ $rc -ne 124 ]] || verdict "DETENIDA (presupuesto agotado)" 30
if [[ $rc -ne 0 ]]; then
  LC_ALL=C grep -ahE '\.swift:[0-9]+:[0-9]+: error:' "$out"/*.log | sed -E 's#^.*/(IntegrationTests|Packages|QSym|UITests)/#\1/#' | sort -u | head -40 > "$out/errores.txt"
  verdict "NO COMPILA" 20
fi

ok=1
symbols() { # nombre → símbolos traducidos del paquete de pruebas de integración
  local bundle; bundle=$(find "build/DerivedData-cm005b-$1/Build/Products" -type d -name QSymIntegrationTests.xctest 2>/dev/null | head -1)
  [[ -n "$bundle" ]] || return 1
  find "$bundle" -type f | while IFS= read -r f; do nm -U "$f" 2>/dev/null; done | xcrun swift demangle; }
need() { # nombre, símbolo, si|no
  local has=no; grep -qF "QSymIntegrationTests.$2" "build/simbolos-cm005/$1.sym" && has=si
  echo "simbolo ${1} · ${2}: ${has} (esperado: ${3})" >> "$out/simbolos.txt"; [[ $has == "$3" ]] || ok=0; }
for name in normal experimental; do
  symbols "$name" > "build/simbolos-cm005/$name.sym" 2>/dev/null || ok=0
  need "$name" PersistenceIntegrationTests si; need "$name" ListenerRemoval si; need "$name" CM005InexistenteControlNegativo no
done
for s in CM005RemovalLimitTests CM005VariantTests CM005MetadataTests; do need normal $s no; need experimental $s si; done
echo "avisos del compilador en los archivos de CM-005: $(LC_ALL=C grep -ahE '(ListenerRemoval|CM005ListenerLifecycleTests|MessagingIntegrationTests|PersistenceIntegrationTests)\.swift:[0-9]+:[0-9]+: warning:' "$out"/*.log | sort -u | grep -c . || true)" > "$out/avisos.txt"
git diff --quiet HEAD -- QSym.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved || { say "ERROR: Package.resolved cambió"; ok=0; }
[[ $ok -eq 1 ]] && verdict COMPILA 0
verdict "NO VALIDO" 20
