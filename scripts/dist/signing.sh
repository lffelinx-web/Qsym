#!/usr/bin/env bash
# Instala o retira los materiales de firma de distribución en un llavero TEMPORAL.
# Uso: scripts/dist/signing.sh install | cleanup
#
# Entradas (secretos del entorno protegido «testflight»; nunca se imprimen):
#   QSYM_DIST_CERT_P12_BASE64, QSYM_DIST_CERT_PASSWORD, QSYM_DIST_PROFILE_BASE64
#   QSYM_APPLE_TEAM_ID, QSYM_DIST_PROFILE_NAME (variables, no secretas)
# Salidas en $GITHUB_ENV: QSYM_KEYCHAIN (ruta del llavero temporal).
set -euo pipefail
umask 077
work="${RUNNER_TEMP:?RUNNER_TEMP requerido}/qsym-signing"
keychain="$work/qsym-dist.keychain-db"
profiles_new="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
profiles_old="$HOME/Library/MobileDevice/Provisioning Profiles"

case "${1:-}" in
  install)
    for v in QSYM_DIST_CERT_P12_BASE64 QSYM_DIST_CERT_PASSWORD QSYM_DIST_PROFILE_BASE64 QSYM_APPLE_TEAM_ID QSYM_DIST_PROFILE_NAME; do
      [[ -n "${!v:-}" ]] || { echo "::error::Falta $v en el entorno protegido «testflight»."; exit 1; }
    done
    mkdir -p "$work" "$profiles_new" "$profiles_old"
    printf '%s' "$QSYM_DIST_CERT_P12_BASE64" | base64 --decode >"$work/cert.p12"
    printf '%s' "$QSYM_DIST_PROFILE_BASE64" | base64 --decode >"$work/profile.mobileprovision"

    # Llavero temporal con contraseña aleatoria (no se reutiliza ningún llavero del sistema).
    kc_pass=$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 32 || true)
    echo "::add-mask::$kc_pass"
    security create-keychain -p "$kc_pass" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain"
    security unlock-keychain -p "$kc_pass" "$keychain"
    security import "$work/cert.p12" -k "$keychain" -P "$QSYM_DIST_CERT_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kc_pass" "$keychain" >/dev/null
    security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
    rm -f "$work/cert.p12"

    # Comprobación del certificado: Apple Distribution del equipo indicado.
    identities=$(security find-identity -v -p codesigning "$keychain")
    grep -q "Apple Distribution: .*(${QSYM_APPLE_TEAM_ID})" <<<"$identities" \
      || { echo "::error::El certificado no es «Apple Distribution» del equipo ${QSYM_APPLE_TEAM_ID}."; exit 1; }

    # Comprobación del perfil: App Store, com.lfaz.qsym, equipo correcto, vigente y con el nombre esperado.
    security cms -D -i "$work/profile.mobileprovision" >"$work/profile.plist"
    pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$work/profile.plist" 2>/dev/null || true; }
    [[ "$(pb Name)" == "$QSYM_DIST_PROFILE_NAME" ]] || { echo "::error::El perfil no se llama «${QSYM_DIST_PROFILE_NAME}»."; exit 1; }
    [[ "$(pb 'Entitlements:application-identifier')" == "${QSYM_APPLE_TEAM_ID}.com.lfaz.qsym" ]] \
      || { echo "::error::El perfil no es para ${QSYM_APPLE_TEAM_ID}.com.lfaz.qsym."; exit 1; }
    [[ -z "$(pb ProvisionedDevices)" ]] || { echo "::error::El perfil tiene dispositivos: no es de App Store."; exit 1; }
    [[ "$(pb 'Entitlements:get-task-allow')" != "true" ]] || { echo "::error::El perfil permite depuración (get-task-allow)."; exit 1; }
    expires=$(pb ExpirationDate)
    [[ $(date -j -f "%a %b %d %T %Z %Y" "$expires" +%s 2>/dev/null || echo 0) -gt $(date +%s) ]] \
      || { echo "::error::El perfil ha caducado o no se pudo leer su fecha ($expires)."; exit 1; }
    uuid=$(pb UUID)
    cp "$work/profile.mobileprovision" "$profiles_new/$uuid.mobileprovision"
    cp "$work/profile.mobileprovision" "$profiles_old/$uuid.mobileprovision"
    echo "Perfil «${QSYM_DIST_PROFILE_NAME}» instalado (caduca: $expires)."
    echo "QSYM_KEYCHAIN=$keychain" >>"$GITHUB_ENV"
    echo "QSYM_PROFILE_UUID=$uuid" >>"$GITHUB_ENV"
    ;;
  cleanup)
    security delete-keychain "$keychain" 2>/dev/null || true
    if [[ -n "${QSYM_PROFILE_UUID:-}" ]]; then
      rm -f "$profiles_new/$QSYM_PROFILE_UUID.mobileprovision" "$profiles_old/$QSYM_PROFILE_UUID.mobileprovision"
    fi
    rm -rf -- "$work"
    echo "Materiales de firma retirados."
    ;;
  *) echo "Uso: $0 install|cleanup" >&2; exit 2 ;;
esac
