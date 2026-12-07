#!/usr/bin/env bash
# Archiva, firma (firma en la nube de Apple) y exporta QSym 0.1.0 — Identity Preview.
# Mismo procedimiento que Nexum (LF’AZ): archivo SIN firmar y exportación con
# -allowProvisioningUpdates y la clave de API de App Store Connect. Apple aplica el
# certificado Apple Distribution gestionado en la nube del equipo y genera el perfil
# App Store de com.lfaz.qsym. No hay .p12 ni perfiles en el runner ni en el repositorio.
#
# Entradas por ENTORNO (nunca interpoladas en la línea de órdenes del workflow):
#   BUILD_NUMBER (1–9999), VARIANT (diagnostics|identity), APPLE_TEAM_ID,
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (secretos), y el plist ya instalado
#   por firebase-config.sh.
# Resultado: build/dist/report/ (sin secretos). El IPA queda en $RUNNER_TEMP y NO se sube.
set -euo pipefail
set +x
umask 077

[[ "$(uname -s)" == Darwin ]] || { echo "::error::Requiere macOS."; exit 1; }
[[ "${BUILD_NUMBER:-}" =~ ^[1-9][0-9]{0,3}$ ]] || { echo "::error::Número de compilación no válido (1–9999)."; exit 1; }
case "${VARIANT:-}" in diagnostics) diag=YES ;; identity) diag=NO ;; *) echo "::error::Variante no válida."; exit 1 ;; esac
[[ "${APPLE_TEAM_ID:-}" == DQ8GKWMTSV ]] || { echo "::error::Equipo de Apple inesperado."; exit 1; }
[[ "${ASC_KEY_ID:-}" =~ ^[A-Z0-9]{10}$ ]] || { echo "::error::ASC_KEY_ID con formato no válido."; exit 1; }
[[ "${ASC_ISSUER_ID:-}" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "::error::ASC_ISSUER_ID con formato no válido."; exit 1; }
: "${ASC_KEY_P8:?Falta ASC_KEY_P8}"
: "${RUNNER_TEMP:?}"
BUNDLE_ID=com.lfaz.qsym

report="build/dist/report"; rm -rf build/dist; mkdir -p "$report"
REDACT="$(cd "$(dirname "$0")" && pwd)/redact.sh"
SESSION="$(mktemp -d "$RUNNER_TEMP/qsym-sign.XXXXXXXX")"
echo "QSYM_SIGN_SESSION=$SESSION" >>"${GITHUB_ENV:-/dev/null}"
cleanup() { local rc=$?; case "$SESSION" in "$RUNNER_TEMP"/qsym-sign.*) rm -rf -- "$SESSION";; esac; exit "$rc"; }
trap cleanup EXIT

# ASC_KEY_P8 contiene el PEM en texto, como en Galería y Horizonte.
printf '%s\n' "$ASC_KEY_P8" >"$SESSION/AuthKey.p8"
openssl pkey -in "$SESSION/AuthKey.p8" -check -noout >/dev/null 2>&1 \
  || { echo "::error::La clave .p8 no es válida (no se muestra su contenido)."; exit 1; }
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$SESSION/AuthKey.p8"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
strict=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)

{ xcodebuild -version; xcrun swift --version; } >"$report/toolchain.txt" 2>&1

# 1. Archivo SIN firmar (como Nexum): ningún certificado en el runner.
xcodebuild archive -project QSym.xcodeproj -scheme QSym -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$SESSION/QSym.xcarchive" \
  -derivedDataPath build/DistDerivedData "${strict[@]}" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=NO \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" QSYM_DIAGNOSTICS="$diag" \
  >"$report/archive.log" 2>&1 || { tail -40 "$report/archive.log" | "$REDACT"; echo "::error::El archivado falló."; exit 1; }

# 2. Exportación para App Store Connect con firma en la nube. Nunca destination=upload.
cat >"$SESSION/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><true/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$SESSION/QSym.xcarchive" -exportPath "$SESSION/export" \
  -exportOptionsPlist "$SESSION/ExportOptions.plist" "${AUTH[@]}" \
  >"$report/export.log" 2>&1 || { tail -40 "$report/export.log" | "$REDACT"; echo "::error::La exportación falló."; exit 1; }
IPA="$SESSION/export/QSym.ipa"
[[ -f "$IPA" ]] || { echo "::error::No se generó el IPA."; exit 1; }

# 3. Verificación del IPA firmado (lo que llegará a TestFlight).
unzip -q "$IPA" -d "$SESSION/ipa"
app="$SESSION/ipa/Payload/QSym.app"
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || echo "<ausente>"; }
codesign -d --entitlements :- "$app" >"$SESSION/entitlements.plist" 2>/dev/null || true
security cms -D -i "$app/embedded.mobileprovision" >"$SESSION/profile.plist" 2>/dev/null || true
fail=0
expect() { local got; got=$(pb "$1" "$3"); if [[ "$got" == "$2" ]]; then echo "✅ $1 = $got"; else echo "❌ $1 = $got (esperado $2)"; fail=1; fi; }
{
  echo "QSym 0.1.0 — Identity Preview · variante $VARIANT · compilación $BUILD_NUMBER · commit ${GITHUB_SHA:-local}"
  expect CFBundleIdentifier "$BUNDLE_ID" "$app/Info.plist"
  expect CFBundleShortVersionString 0.1.0 "$app/Info.plist"
  expect CFBundleVersion "$BUILD_NUMBER" "$app/Info.plist"
  expect MinimumOSVersion 26.0 "$app/Info.plist"
  expect QSymBackend remote "$app/Info.plist"
  expect QSymBackendOverridable NO "$app/Info.plist"
  expect QSymExpectedFirebaseProject lfaz-qsym-dev "$app/Info.plist"
  expect QSymDiagnostics "$diag" "$app/Info.plist"
  expect PROJECT_ID lfaz-qsym-dev "$app/GoogleService-Info.plist"
  expect BUNDLE_ID "$BUNDLE_ID" "$app/GoogleService-Info.plist"
  expect application-identifier "$APPLE_TEAM_ID.$BUNDLE_ID" "$SESSION/entitlements.plist"
  expect com.apple.developer.team-identifier "$APPLE_TEAM_ID" "$SESSION/entitlements.plist"
  [[ "$(pb get-task-allow "$SESSION/entitlements.plist")" != true ]] && echo "✅ Sin get-task-allow" || { echo "❌ get-task-allow activo"; fail=1; }
  groups=$(pb keychain-access-groups:0 "$SESSION/entitlements.plist")
  [[ "$groups" == "<ausente>" || "$groups" == "$APPLE_TEAM_ID.$BUNDLE_ID" ]] \
    && echo "✅ Grupo de llavero propio de la app" || { echo "❌ Grupo de llavero inesperado: $groups"; fail=1; }
  codesign --verify --deep --strict "$app" && echo "✅ Firma válida" || { echo "❌ Firma no válida"; fail=1; }
  authority=$(codesign -dv --verbose=2 "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)
  # La autoridad incluye el nombre de la persona titular: se valida, pero nunca se imprime.
  if [[ "$authority" == "Apple Distribution: "*" ($APPLE_TEAM_ID)" ]]; then echo "✅ Firmado con Apple Distribution (equipo $APPLE_TEAM_ID)"
  else echo "❌ La autoridad no es Apple Distribution del equipo $APPLE_TEAM_ID"; fail=1; fi
  expect Entitlements:application-identifier "$APPLE_TEAM_ID.$BUNDLE_ID" "$SESSION/profile.plist"
  [[ "$(pb ProvisionedDevices "$SESSION/profile.plist")" == "<ausente>" ]] && echo "✅ Perfil de App Store (sin dispositivos)" || { echo "❌ El perfil incluye dispositivos"; fail=1; }
  echo "Perfil: $(pb Name "$SESSION/profile.plist") · caduca $(pb ExpirationDate "$SESSION/profile.plist")"
  [[ -f "$app/Assets.car" ]] && echo "✅ Catálogo de recursos (icono V2) incluido" || { echo "❌ Falta Assets.car"; fail=1; }
} | "$REDACT" | tee "$report/verification.txt"
grep -q "❌" "$report/verification.txt" && { echo "::error::La verificación del IPA falló."; exit 1; }

# 4. Huella y manifiesto (sin secretos). El IPA se conserva solo durante el trabajo.
sha=$(shasum -a 256 "$IPA" | cut -d' ' -f1)
cat >"$report/manifest.json" <<JSON
{"source_sha":"${GITHUB_SHA:-local}","ref":"${GITHUB_REF:-local}","team_id":"$APPLE_TEAM_ID","bundle_id":"$BUNDLE_ID",
 "version":"0.1.0","build":"$BUILD_NUMBER","variant":"$VARIANT","ipa_sha256":"$sha","run_id":"${GITHUB_RUN_ID:-local}",
 "signing":"Apple cloud signing (Apple Distribution, cloud-managed)","internal_only_requested":true,"uploaded":false}
JSON
mkdir -p "$RUNNER_TEMP/qsym-ipa"; cp "$IPA" "$RUNNER_TEMP/qsym-ipa/QSym.ipa"
"$REDACT" --files "$report"
echo "IPA verificado (SHA-256 $sha). No se ha subido a App Store Connect."
