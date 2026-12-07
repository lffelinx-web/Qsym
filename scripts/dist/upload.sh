#!/usr/bin/env bash
# Sube a TestFlight el IPA verificado en este mismo trabajo (procedimiento de Nexum: altool + clave de API).
# Solo con autorización explícita: variable APPLE_UPLOAD_ENABLED=true **y** entrada
# authorization=UPLOAD_INTERNAL_TESTFLIGHT. Comprueba que el IPA es el del manifiesto.
set -euo pipefail
set +x
umask 077
[[ "${UPLOAD_ENABLED:-false}" == true ]] || { echo "::error::Subida no habilitada (APPLE_UPLOAD_ENABLED)."; exit 1; }
[[ "${UPLOAD_AUTHORIZATION:-}" == UPLOAD_INTERNAL_TESTFLIGHT ]] || { echo "::error::Falta la autorización explícita."; exit 1; }
[[ "${ASC_KEY_ID:-}" =~ ^[A-Z0-9]{10}$ ]] && [[ "${ASC_ISSUER_ID:-}" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "::error::Clave de API con formato no válido."; exit 1; }
: "${ASC_KEY_P8:?}" "${RUNNER_TEMP:?}"
ipa="$RUNNER_TEMP/qsym-ipa/QSym.ipa"
expected=$(sed -nE 's/.*"ipa_sha256":"([0-9a-f]{64})".*/\1/p' build/dist/report/manifest.json)
# Solo se sube el IPA que Apple acaba de validar en este mismo trabajo (misma huella).
grep -q '"apple_validation":true' build/dist/report/manifest.json \
  || { echo "::error::El IPA no tiene la validación previa de Apple."; exit 1; }
[[ -f "$ipa" && -n "$expected" && "$(shasum -a 256 "$ipa" | cut -d' ' -f1)" == "$expected" ]] \
  || { echo "::error::El IPA no coincide con el manifiesto verificado."; exit 1; }
SESSION="$(mktemp -d "$RUNNER_TEMP/qsym-upload.XXXXXXXX")"
cleanup() { local rc=$?; case "$SESSION" in "$RUNNER_TEMP"/qsym-upload.*) rm -rf -- "$SESSION";; esac; exit "$rc"; }
trap cleanup EXIT
mkdir -p "$SESSION/keys"
printf '%s\n' "$ASC_KEY_P8" >"$SESSION/keys/AuthKey_${ASC_KEY_ID}.p8"
export API_PRIVATE_KEYS_DIR="$SESSION/keys"
xcrun altool --upload-app --type ios --file "$ipa" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" \
  2>&1 | "$(dirname "$0")/redact.sh" | tee build/dist/report/upload.log
echo "Subida completada (IPA $expected). El procesamiento y la asignación al grupo interno se comprueban en App Store Connect."
