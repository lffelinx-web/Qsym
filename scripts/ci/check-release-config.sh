#!/usr/bin/env bash
# Compila QSym en configuración Release (simulador, sin firma) y verifica que la
# compilación distribuida lleva incrustado el backend remoto, sin depender de
# variables del esquema de Xcode. Uso: scripts/ci/check-release-config.sh <UDID>
set -euo pipefail
udid="${1:?UDID requerido}"
QSYM_CONFIGURATION=Release scripts/ci/xcodebuild.sh build "$udid" >/dev/null

app="build/DerivedData/Build/Products/Release-iphonesimulator/QSym.app"
plist="$app/Info.plist"
[[ -f "$plist" ]] || { echo "::error::No se encontró $plist"; exit 1; }
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null || echo "<ausente>"; }

fail=0
expect() { # clave, valor esperado
  local got; got=$(value "$1")
  if [[ "$got" == "$2" ]]; then echo "✅ $1 = $got"; else echo "❌ $1 = $got (esperado $2)"; fail=1; fi
}
expect QSymBackend remote
expect QSymBackendOverridable NO
expect QSymExpectedFirebaseProject lfaz-qsym-dev
expect CFBundleIdentifier com.lfaz.qsym
expect CFBundleShortVersionString 0.2.0
expect CFBundleDisplayName QSym
expect QSymDiagnostics NO

# La CI pública no tiene ni debe tener la configuración real.
if [[ -e "$app/GoogleService-Info.plist" ]]; then
  echo "❌ La compilación de la CI pública contiene GoogleService-Info.plist"; fail=1
else
  echo "✅ Sin GoogleService-Info.plist en la compilación pública (en TestFlight lo inyecta el workflow de distribución)"
fi
# Ninguna variable $(…) sin resolver en el Info.plist final.
if grep -q '\$(' <(plutil -convert xml1 -o - "$plist"); then
  echo "❌ Hay ajustes sin resolver en Info.plist"; fail=1
else
  echo "✅ Todos los ajustes del Info.plist resueltos"
fi
exit $fail
