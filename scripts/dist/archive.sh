#!/usr/bin/env bash
# Archiva, firma (firma en la nube de Apple), verifica y valida con Apple QSym 0.1.0 — Identity Preview.
#
# Candidato (corrección del ITMS-90035, build 2 rechazada):
#   archivo con firma AD HOC (CODE_SIGN_IDENTITY=-), para que Xcode firme cada framework embebido
#   al copiarlo en lugar de conservar la firma de su proveedor, y exportación con la firma en la
#   nube (-allowProvisioningUpdates + clave de API). Sin certificados ni perfiles en el runner.
# Control (solo con ROOT_CAUSE_EXPERIMENT=true): el método de la build 2 (archivo sin firmar),
#   inspeccionado y validado con Apple para confirmar la causa. Su resultado se informa, no bloquea.
#
# Bloqueante para el candidato: cualquier fallo en la verificación de Info.plist, en la de CADA
# binario Mach-O (inspect-signatures.sh distribution), en la correspondencia con el perfil o en la
# validación remota de Apple (altool --validate-app, que NO crea ninguna compilación).
#
# Entradas por ENTORNO (nunca interpoladas en la línea de órdenes del workflow):
#   BUILD_NUMBER (1–9999), VARIANT (diagnostics|identity), APPLE_TEAM_ID, ASC_KEY_ID,
#   ASC_ISSUER_ID, ASC_KEY_P8 (secretos), ROOT_CAUSE_EXPERIMENT (true|false).
# Resultado: build/dist/report/ (redactado, sin secretos) y el IPA validado en $RUNNER_TEMP/qsym-ipa.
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
experiment="${ROOT_CAUSE_EXPERIMENT:-false}"; [[ "$experiment" =~ ^(true|false)$ ]] || { echo "::error::ROOT_CAUSE_EXPERIMENT no válido."; exit 1; }
BUNDLE_ID=com.lfaz.qsym
HERE="$(cd "$(dirname "$0")" && pwd)"; REDACT="$HERE/redact.sh"; INSPECT="$HERE/inspect-signatures.sh"

report="build/dist/report"; rm -rf build/dist; mkdir -p "$report"
SESSION="$(mktemp -d "$RUNNER_TEMP/qsym-sign.XXXXXXXX")"
cleanup() { local rc=$?; case "$SESSION" in "$RUNNER_TEMP"/qsym-sign.*) rm -rf -- "$SESSION";; esac; exit "$rc"; }
trap cleanup EXIT

# Clave de API (PEM en texto, como en Galería y Horizonte), solo en el directorio temporal.
mkdir -p "$SESSION/keys"
printf '%s\n' "$ASC_KEY_P8" >"$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8"
openssl pkey -in "$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8" -check -noout >/dev/null 2>&1 \
  || { echo "::error::La clave .p8 no es válida (no se muestra su contenido)."; exit 1; }
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
strict=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
{ xcodebuild -version; xcrun swift --version; } >"$report/toolchain.txt" 2>&1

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

# build_ipa <nombre> <ajustes de firma del archivo…> → $SESSION/<nombre>/export/QSym.ipa
build_ipa() {
  local name="$1"; shift
  local dir="$SESSION/$name"; mkdir -p "$dir"
  xcodebuild archive -project QSym.xcodeproj -scheme QSym -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$dir/QSym.xcarchive" \
    -derivedDataPath "build/DistDerivedData-$name" "${strict[@]}" \
    DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" QSYM_DIAGNOSTICS="$diag" "$@" \
    >"$report/archive-$name.log" 2>&1 || { tail -40 "$report/archive-$name.log" | "$REDACT"; echo "::error::Archivado «$name» fallido."; return 1; }
  # Firma de los binarios EN EL ARCHIVO (antes de exportar): diagnóstico de la causa.
  "$INSPECT" "$dir/QSym.xcarchive/Products/Applications/QSym.app" report 2>&1 | "$REDACT" >"$report/archive-signatures-$name.txt"
  xcodebuild -exportArchive -archivePath "$dir/QSym.xcarchive" -exportPath "$dir/export" \
    -exportOptionsPlist "$SESSION/ExportOptions.plist" "${AUTH[@]}" \
    >"$report/export-$name.log" 2>&1 || { tail -40 "$report/export-$name.log" | "$REDACT"; echo "::error::Exportación «$name» fallida."; return 1; }
  # Registros detallados de distribución de Xcode (firma en la nube), redactados al final.
  local logs; logs=$(sed -nE 's/.*Created bundle at path "([^"]+\.xcdistributionlogs)".*/\1/p' "$report/export-$name.log" | head -1)
  if [[ -n "$logs" && -d "$logs" ]]; then
    mkdir -p "$report/distribution-logs-$name"
    find "$logs" -type f \( -name '*.log' -o -name '*.txt' -o -name '*.plist' \) -size -5M -exec cp {} "$report/distribution-logs-$name/" \; 2>/dev/null || true
  fi
  [[ -f "$dir/export/QSym.ipa" ]] || { echo "::error::No se generó el IPA «$name»."; return 1; }
  # Extracción con ditto (herramienta de Apple, conserva el formato del paquete).
  ditto -x -k "$dir/export/QSym.ipa" "$dir/ipa"
}

# validate_ipa <ipa> <informe> → 0 si Apple valida el IPA (sin crear ninguna compilación)
validate_ipa() {
  API_PRIVATE_KEYS_DIR="$SESSION/keys" xcrun altool --validate-app --type ios --file "$1" \
    --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" 2>&1 | "$REDACT" >"$2"
  local rc=${PIPESTATUS[0]}
  grep -E "No errors validating|VALIDATION SUCCEEDED|VALIDATION FAILED|ERROR|ITMS-|code = [0-9]+|The file at path" "$2" | head -20
  # Válido solo si altool termina bien Y el registro no contiene errores de Apple.
  [[ $rc -eq 0 ]] && ! grep -qE "VALIDATION FAILED|ITMS-9[0-9]{4}|code = 9[0-9]{4}|ERROR:" "$2"
}

# --- Control experimental: método de la build 2 (no bloquea) ---------------------------------
if [[ "$experiment" == true ]]; then
  echo "== Control: archivo sin firmar (método de la build 2)"
  if build_ipa control CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=NO; then
    "$INSPECT" "$SESSION/control/ipa/Payload/QSym.app" report 2>&1 | "$REDACT" | tee "$report/control-signatures.txt"
    validate_ipa "$SESSION/control/export/QSym.ipa" "$report/control-validation.log" \
      && echo "Control: Apple VALIDA el IPA" | tee "$report/control-result.txt" \
      || echo "Control: Apple RECHAZA el IPA (esperado si la causa es la firma de los binarios)" | tee "$report/control-result.txt"
  else
    echo "Control: no se pudo generar" | tee "$report/control-result.txt"
  fi
  # Variante: mismo candidato (ad hoc) con Xcode 26.3, la versión con la que Nexum firma en la nube.
  if [[ -d /Applications/Xcode_26.3.app ]]; then
    echo "== Variante: candidato con Xcode 26.3"
    if ( export DEVELOPER_DIR=/Applications/Xcode_26.3.app/Contents/Developer
         { xcodebuild -version; } >"$report/toolchain-xcode263.txt" 2>&1
         build_ipa xcode263 CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES \
           CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES PROVISIONING_PROFILE_SPECIFIER= ); then
      "$INSPECT" "$SESSION/xcode263/ipa/Payload/QSym.app" report 2>&1 | "$REDACT" | tee "$report/xcode263-signatures.txt"
      validate_ipa "$SESSION/xcode263/export/QSym.ipa" "$report/xcode263-validation.log" \
        && echo "Xcode 26.3: Apple VALIDA el IPA" | tee "$report/xcode263-result.txt" \
        || echo "Xcode 26.3: Apple RECHAZA el IPA" | tee "$report/xcode263-result.txt"
    else
      echo "Xcode 26.3: no se pudo generar" | tee "$report/xcode263-result.txt"
    fi
  else
    echo "Xcode 26.3 no está instalado en el runner: variante omitida" | tee "$report/xcode263-result.txt"
  fi
  ls -d /Applications/Xcode*.app 2>/dev/null | sed 's#/Applications/##' >"$report/xcode-installed.txt"
fi

# --- Candidato: archivo con firma ad hoc + firma en la nube (bloqueante) ----------------------
echo "== Candidato: archivo con firma ad hoc + exportación con firma en la nube"
build_ipa candidate CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES PROVISIONING_PROFILE_SPECIFIER= \
  || { "$REDACT" --files "$report"; exit 1; }
IPA="$SESSION/candidate/export/QSym.ipa"; app="$SESSION/candidate/ipa/Payload/QSym.app"

pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || echo "<ausente>"; }
fail=0
expect() { local got; got=$(pb "$1" "$3"); if [[ "$got" == "$2" ]]; then echo "✅ $1 = $got"; else echo "❌ $1 = $got (esperado $2)"; fail=1; fi; }
set +e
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
  [[ -f "$app/Assets.car" ]] && echo "✅ Catálogo de recursos (icono V2) incluido" || { echo "❌ Falta Assets.car"; fail=1; }
  echo "--- Firma de cada binario Mach-O, cadena de confianza, entitlements y perfil"
  "$INSPECT" "$app" distribution "$APPLE_TEAM_ID" || fail=1
  exit $fail
} 2>&1 | "$REDACT" | tee "$report/verification.txt"
verify_rc=${PIPESTATUS[0]}
set -e
[[ $verify_rc -eq 0 ]] && ! grep -q "❌" "$report/verification.txt" \
  || { "$REDACT" --files "$report"; echo "::error::La verificación del IPA falló: no se valida ni se sube."; exit 1; }

# Validación remota de Apple del MISMO IPA que, en su caso, se subirá (no crea compilación).
sha=$(shasum -a 256 "$IPA" | cut -d' ' -f1)
echo "== Validación con Apple (altool --validate-app) del IPA $sha"
if validate_ipa "$IPA" "$report/validation.log"; then validated=true; echo "✅ Apple valida el IPA"
else validated=false; fi
cat >"$report/manifest.json" <<JSON
{"source_sha":"${GITHUB_SHA:-local}","ref":"${GITHUB_REF:-local}","team_id":"$APPLE_TEAM_ID","bundle_id":"$BUNDLE_ID",
 "version":"0.1.0","build":"$BUILD_NUMBER","variant":"$VARIANT","ipa_sha256":"$sha","run_id":"${GITHUB_RUN_ID:-local}",
 "signing":"ad hoc archive + Apple cloud signing (Apple Distribution, cloud-managed)","apple_validation":$validated,
 "internal_only_requested":true,"uploaded":false}
JSON
"$REDACT" --files "$report"
[[ "$validated" == true ]] || { echo "::error::Apple no valida el IPA: no se sube."; exit 1; }
mkdir -p "$RUNNER_TEMP/qsym-ipa"; cp "$IPA" "$RUNNER_TEMP/qsym-ipa/QSym.ipa"
echo "IPA verificado y validado por Apple (SHA-256 $sha). No se ha subido a App Store Connect."
