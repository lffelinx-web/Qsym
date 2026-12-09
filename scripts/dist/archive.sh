#!/usr/bin/env bash
# Archiva, firma, verifica y valida con Apple QSym (desde C5: 0.2.0 — First Connection).
#
# Firma (SIGNING_MODE):
#   local (por defecto, aprobada por LF'AZ tras el informe F0 §12): certificado Apple Distribution
#     del equipo (.p12 de los secretos del entorno «testflight») en un llavero TEMPORAL y perfil App
#     Store de com.lfaz.qsym preparado con la API (scripts/dist/signing.sh). Exportación MANUAL: sin
#     -allowProvisioningUpdates, de modo que Apple nunca firma en la nube.
#   cloud: firma en la nube de Apple (builds 2–v4). Su requisito designado escribe el CN en NFD
#     frente al NFC del certificado (ITMS-90035, foro 855975 / FB24633162); solo para comprobar si
#     Apple lo ha corregido. La verificación por binario la bloquea mientras persista.
# El archivo se compila con firma AD HOC (cada framework embebido se firma al copiarlo) y la
# exportación lo vuelve a firmar entero con la identidad de distribución.
#
# Bloqueante: cualquier fallo en la verificación de Info.plist, en la de CADA binario Mach-O
# (inspect-signatures.sh distribution, que incluye la comparación NFC/NFD del CN del certificado con
# el del requisito designado), en la correspondencia con el perfil o en la validación remota de
# Apple (altool --validate-app, que NO crea ninguna compilación).
#
# Entradas por ENTORNO (nunca interpoladas en la línea de órdenes del workflow):
#   BUILD_NUMBER (1–9999), VARIANT (diagnostics|identity), SIGNING_MODE (local|cloud), APPLE_TEAM_ID,
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8, APPLE_DIST_CERT_P12_BASE64, APPLE_DIST_CERT_P12_PASSWORD.
# Resultado: build/dist/report/ (redactado, sin secretos) y el IPA validado en $RUNNER_TEMP/qsym-ipa.
set -euo pipefail
set +x
umask 077

[[ "$(uname -s)" == Darwin ]] || { echo "::error::Requiere macOS."; exit 1; }
[[ "${BUILD_NUMBER:-}" =~ ^[1-9][0-9]{0,3}$ ]] || { echo "::error::Número de compilación no válido (1–9999)."; exit 1; }
case "${VARIANT:-}" in diagnostics) diag=YES ;; identity) diag=NO ;; *) echo "::error::Variante no válida."; exit 1 ;; esac
mode="${SIGNING_MODE:-local}"; [[ "$mode" =~ ^(local|cloud)$ ]] || { echo "::error::SIGNING_MODE no válido."; exit 1; }
[[ "${APPLE_TEAM_ID:-}" == DQ8GKWMTSV ]] || { echo "::error::Equipo de Apple inesperado."; exit 1; }
[[ "${ASC_KEY_ID:-}" =~ ^[A-Z0-9]{10}$ ]] || { echo "::error::ASC_KEY_ID con formato no válido."; exit 1; }
[[ "${ASC_ISSUER_ID:-}" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "::error::ASC_ISSUER_ID con formato no válido."; exit 1; }
: "${ASC_KEY_P8:?Falta ASC_KEY_P8}"
: "${RUNNER_TEMP:?}"
BUNDLE_ID=com.lfaz.qsym
HERE="$(cd "$(dirname "$0")" && pwd)"; REDACT="$HERE/redact.sh"; INSPECT="$HERE/inspect-signatures.sh"; SIGNING="$HERE/signing.sh"
# Archivo PRIVADO del trabajo con el nombre del titular (NFC/NFD) para eliminarlo de los informes.
export QSYM_PRIVATE_NAMES="$RUNNER_TEMP/qsym-private-names.txt"

report="build/dist/report"; rm -rf build/dist; mkdir -p "$report"
SESSION="$(mktemp -d "$RUNNER_TEMP/qsym-sign.XXXXXXXX")"
cleanup() {
  local rc=$?
  [[ "$mode" == local ]] && { "$SIGNING" cleanup 2>&1 | "$REDACT" | tee -a "$report/signing.txt" || true; }
  case "$SESSION" in "$RUNNER_TEMP"/qsym-sign.*) rm -rf -- "$SESSION";; esac
  exit "$rc"
}
trap cleanup EXIT

# Clave de API (PEM en texto, como en Galería y Horizonte), solo en el directorio temporal.
mkdir -p "$SESSION/keys"
printf '%s\n' "$ASC_KEY_P8" >"$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8"
openssl pkey -in "$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8" -check -noout >/dev/null 2>&1 \
  || { echo "::error::La clave .p8 no es válida (no se muestra su contenido)."; exit 1; }
strict=(-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
{ xcodebuild -version; xcrun swift --version; } >"$report/toolchain.txt" 2>&1

if [[ "$mode" == local ]]; then
  # Identidad en llavero temporal + perfil App Store (bloqueante; el .p12 no se escribe en el informe).
  set +e
  ASC_KEY_PATH="$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8" "$SIGNING" install 2>&1 | "$REDACT" | tee "$report/signing.txt"
  sign_rc=${PIPESTATUS[0]}
  set -e
  [[ $sign_rc -eq 0 ]] || { "$REDACT" --files "$report"; echo "::error::No se pudo preparar la firma local: no se compila."; exit 1; }
  # shellcheck disable=SC1091
  source "$RUNNER_TEMP/qsym-signing/signing.env"
  [[ "$QSYM_SIGNING_SHA1" =~ ^[0-9A-F]{40}$ && "$QSYM_PROFILE_UUID" =~ ^[0-9A-Fa-f-]{36}$ ]] \
    || { echo "::error::Datos de firma local no válidos."; exit 1; }
  EXPORT_AUTH=()   # sin -allowProvisioningUpdates: Apple no puede firmar en la nube
  signing_plist="  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>$QSYM_SIGNING_SHA1</string>
  <key>provisioningProfiles</key><dict><key>$BUNDLE_ID</key><string>$QSYM_PROFILE_UUID</string></dict>"
  signing_desc="ad hoc archive + local Apple Distribution certificate $QSYM_CERT_ID (temporary keychain) + App Store profile $QSYM_PROFILE_UUID"
else
  EXPORT_AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8"
               -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  signing_plist="  <key>signingStyle</key><string>automatic</string>"
  signing_desc="ad hoc archive + Apple cloud signing (Apple Distribution, cloud-managed)"
fi

cat >"$SESSION/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
$signing_plist
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><true/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
plutil -lint "$SESSION/ExportOptions.plist" >/dev/null || { echo "::error::ExportOptions.plist no válido."; exit 1; }

# build_ipa <nombre> <ajustes de firma del archivo…> → $SESSION/<nombre>/export/QSym.ipa
build_ipa() {
  local name="$1"; shift
  local dir="$SESSION/$name"; mkdir -p "$dir"
  xcodebuild archive -project QSym.xcodeproj -scheme QSym -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$dir/QSym.xcarchive" \
    -derivedDataPath "build/DistDerivedData-$name" "${strict[@]}" \
    DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" QSYM_DIAGNOSTICS="$diag" "$@" \
    >"$report/archive-$name.log" 2>&1 || { tail -40 "$report/archive-$name.log" | "$REDACT"; echo "::error::Archivado «${name}» fallido."; return 1; }
  # Firma de los binarios EN EL ARCHIVO (antes de exportar): solo informe.
  "$INSPECT" "$dir/QSym.xcarchive/Products/Applications/QSym.app" report 2>&1 | "$REDACT" >"$report/archive-signatures-$name.txt"
  xcodebuild -exportArchive -archivePath "$dir/QSym.xcarchive" -exportPath "$dir/export" \
    -exportOptionsPlist "$SESSION/ExportOptions.plist" ${EXPORT_AUTH[@]+"${EXPORT_AUTH[@]}"} \
    >"$report/export-$name.log" 2>&1 || { tail -40 "$report/export-$name.log" | "$REDACT"; echo "::error::Exportación «${name}» fallida."; return 1; }
  # Los registros detallados de distribución de Xcode (.xcdistributionlogs) NO se publican nunca:
  # contienen el nombre del titular en formas que ningún filtro genérico garantiza (p. ej., como
  # nombre del equipo). Se descartan con el directorio temporal del trabajo.
  [[ -f "$dir/export/QSym.ipa" ]] || { echo "::error::No se generó el IPA «${name}»."; return 1; }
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

# --- Candidato: archivo con firma ad hoc + exportación firmada (bloqueante) --------------------
echo "== Candidato: archivo con firma ad hoc + exportación con firma $mode"
build_ipa candidate CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES PROVISIONING_PROFILE_SPECIFIER= \
  || { "$REDACT" --files "$report"; exit 1; }
IPA="$SESSION/candidate/export/QSym.ipa"; app="$SESSION/candidate/ipa/Payload/QSym.app"

pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || echo "<ausente>"; }
fail=0
expect() { local got; got=$(pb "$1" "$3"); if [[ "$got" == "$2" ]]; then echo "✅ $1 = $got"; else echo "❌ $1 = $got (esperado $2)"; fail=1; fi; }
set +e
{
  echo "QSym 0.2.0 — First Connection · variante $VARIANT · compilación $BUILD_NUMBER · firma $mode · commit ${GITHUB_SHA:-local}"
  expect CFBundleIdentifier "$BUNDLE_ID" "$app/Info.plist"
  expect CFBundleShortVersionString 0.2.0 "$app/Info.plist"
  expect CFBundleVersion "$BUILD_NUMBER" "$app/Info.plist"
  expect MinimumOSVersion 26.0 "$app/Info.plist"
  expect QSymBackend remote "$app/Info.plist"
  expect QSymBackendOverridable NO "$app/Info.plist"
  expect QSymExpectedFirebaseProject lfaz-qsym-dev "$app/Info.plist"
  expect QSymDiagnostics "$diag" "$app/Info.plist"
  expect PROJECT_ID lfaz-qsym-dev "$app/GoogleService-Info.plist"
  expect BUNDLE_ID "$BUNDLE_ID" "$app/GoogleService-Info.plist"
  [[ -f "$app/Assets.car" ]] && echo "✅ Catálogo de recursos (icono V2) incluido" || { echo "❌ Falta Assets.car"; fail=1; }
  if [[ "$mode" == local ]]; then
    prof_uuid=$(security cms -D -i "$app/embedded.mobileprovision" 2>/dev/null | plutil -extract UUID raw -o - - 2>/dev/null)
    [[ -n "$prof_uuid" && "$(tr 'A-F' 'a-f' <<<"$prof_uuid")" == "$(tr 'A-F' 'a-f' <<<"$QSYM_PROFILE_UUID")" ]] \
      && echo "✅ Perfil incrustado = perfil preparado ($QSYM_PROFILE_UUID)" || { echo "❌ El perfil incrustado no es el preparado"; fail=1; }
  fi
  echo "--- Firma de cada binario Mach-O, NFC/NFD del CN, cadena de confianza, entitlements y perfil"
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
 "version":"0.2.0","build":"$BUILD_NUMBER","variant":"$VARIANT","ipa_sha256":"$sha","run_id":"${GITHUB_RUN_ID:-local}",
 "signing_mode":"$mode","signing":"$signing_desc","apple_validation":$validated,
 "internal_only_requested":true,"uploaded":false}
JSON
"$REDACT" --files "$report"
[[ "$validated" == true ]] || { echo "::error::Apple no valida el IPA: no se sube."; exit 1; }
mkdir -p "$RUNNER_TEMP/qsym-ipa"; cp "$IPA" "$RUNNER_TEMP/qsym-ipa/QSym.ipa"
echo "IPA verificado y validado por Apple (SHA-256 $sha). No se ha subido a App Store Connect."
