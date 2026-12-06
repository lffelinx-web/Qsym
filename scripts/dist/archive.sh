#!/usr/bin/env bash
# Archiva, verifica y exporta QSym 0.1.0 — Identity Preview para App Store Connect.
# Uso: scripts/dist/archive.sh <número de compilación> <diagnostics|identity>
#   diagnostics: variante interna F0 (QSymDiagnostics=YES: abre la pantalla de diagnóstico).
#   identity:    flujo de identidad (QSymDiagnostics=NO).
# Requiere: signing.sh install y firebase-config.sh install ya ejecutados.
# Resultado: build/dist/export/QSym.ipa (NO se sube; la subida es un paso aparte y autorizado)
# y build/dist/report/ (informe sin secretos, apto para artefacto).
set -euo pipefail
build_number="${1:?número de compilación requerido}"
[[ "$build_number" =~ ^[0-9]+$ ]] || { echo "::error::Número de compilación no válido: $build_number"; exit 1; }
variant="${2:?variante requerida: diagnostics|identity}"
case "$variant" in diagnostics) diag=YES ;; identity) diag=NO ;; *) echo "::error::Variante no válida: $variant"; exit 1 ;; esac
: "${QSYM_APPLE_TEAM_ID:?}" "${QSYM_DIST_PROFILE_NAME:?}" "${QSYM_KEYCHAIN:?}"

dist="build/dist"; archive="$dist/QSym.xcarchive"; report="$dist/report"
rm -rf "$dist"; mkdir -p "$report"
strict=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)

xcodebuild archive -project QSym.xcodeproj -scheme QSym -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$archive" -derivedDataPath build/DistDerivedData \
  "${strict[@]}" \
  DEVELOPMENT_TEAM="$QSYM_APPLE_TEAM_ID" \
  QSYM_DISTRIBUTION_PROFILE="$QSYM_DIST_PROFILE_NAME" \
  CURRENT_PROJECT_VERSION="$build_number" \
  QSYM_DIAGNOSTICS="$diag" \
  OTHER_CODE_SIGN_FLAGS="--keychain $QSYM_KEYCHAIN" \
  2>&1 | tee "$report/archive.log" | grep -E "error:|warning: .*QSym|ARCHIVE (SUCCEEDED|FAILED)" || true
grep -q "ARCHIVE SUCCEEDED" "$report/archive.log" || { echo "::error::El archivado falló (ver archive.log)."; exit 1; }

# --- Verificación del archivo (antes de exportar) ---------------------------------------
app="$archive/Products/Applications/QSym.app"
info="$app/Info.plist"
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || echo "<ausente>"; }
fail=0
expect() { local got; got=$(pb "$1" "$3"); if [[ "$got" == "$2" ]]; then echo "✅ $1 = $got"; else echo "❌ $1 = $got (esperado $2)"; fail=1; fi; }
{
  echo "QSym 0.1.0 — Identity Preview · variante ${variant} · compilación $build_number · commit ${GITHUB_SHA:-local}"
  expect CFBundleIdentifier com.lfaz.qsym "$info"
  expect CFBundleShortVersionString 0.1.0 "$info"
  expect CFBundleVersion "$build_number" "$info"
  expect CFBundleDisplayName QSym "$info"
  expect QSymBackend remote "$info"
  expect QSymBackendOverridable NO "$info"
  expect QSymExpectedFirebaseProject lfaz-qsym-dev "$info"
  expect QSymDiagnostics "$diag" "$info"
  expect PROJECT_ID lfaz-qsym-dev "$app/GoogleService-Info.plist"
  expect BUNDLE_ID com.lfaz.qsym "$app/GoogleService-Info.plist"
  codesign --verify --deep --strict "$app" && echo "✅ Firma válida" || { echo "❌ Firma no válida"; fail=1; }
  authority=$(codesign -dv --verbose=2 "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)
  [[ "$authority" == "Apple Distribution: "* ]] && echo "✅ Firmado con $authority" || { echo "❌ Autoridad: $authority"; fail=1; }
  codesign -d --entitlements :- "$app" 2>/dev/null >"$report/entitlements.plist" || true
  [[ "$(pb get-task-allow "$report/entitlements.plist")" != "true" ]] && echo "✅ Sin get-task-allow" || { echo "❌ get-task-allow activo"; fail=1; }
  [[ -f "$app/Assets.car" ]] && echo "✅ Catálogo de recursos (icono V2) incluido" || { echo "❌ Falta Assets.car"; fail=1; }
} | tee "$report/verification.txt"
grep -q "❌" "$report/verification.txt" && { echo "::error::La verificación del archivo falló."; exit 1; }

# --- Exportación para App Store Connect (sin subir) ------------------------------------
cat >"$dist/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>$QSYM_APPLE_TEAM_ID</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict><key>com.lfaz.qsym</key><string>$QSYM_DIST_PROFILE_NAME</string></dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><true/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$dist/export" \
  -exportOptionsPlist "$dist/ExportOptions.plist" 2>&1 | tee "$report/export.log" | grep -E "error:|EXPORT (SUCCEEDED|FAILED)" || true
[[ -f "$dist/export/QSym.ipa" ]] || { echo "::error::No se generó el IPA."; exit 1; }
shasum -a 256 "$dist/export/QSym.ipa" | tee "$report/ipa.sha256"
echo "IPA listo en $dist/export/QSym.ipa (no se ha subido a App Store Connect)."
