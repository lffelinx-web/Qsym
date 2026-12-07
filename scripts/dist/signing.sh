#!/usr/bin/env bash
# Firma LOCAL de QSym: identidad Apple Distribution en un llavero TEMPORAL del runner y perfil App
# Store de com.lfaz.qsym. Sustituye a la firma en la nube, cuyo requisito designado escribe el CN en
# NFD frente al NFC del certificado (ITMS-90035; foro 855975 / FB24633162; informe F0 §12).
#
#   signing.sh install                   comprueba el .p12, el equipo y el certificado en App Store
#                                        Connect, prepara el perfil y crea el llavero temporal
#   signing.sh cleanup                   borra llavero, perfil instalado y material de firma (idempotente)
#   signing.sh inspect-p12 <p12> <dir>   solo comprobaciones locales del .p12 (también para la CI pública)
#
# Entorno (install): APPLE_DIST_CERT_P12_BASE64, APPLE_DIST_CERT_P12_PASSWORD (secretos del entorno
#   «testflight»), APPLE_TEAM_ID, ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (.p8 ya escrita por archive.sh),
#   RUNNER_TEMP. inspect-p12 usa APPLE_DIST_CERT_P12_PASSWORD y APPLE_TEAM_ID.
# Estado: $RUNNER_TEMP/qsym-signing/ (llavero, perfil, signing.env sin secretos). Nunca se publica.
# PRIVACIDAD: nunca imprime el sujeto del certificado (contiene el nombre del titular), solo el tipo,
# el equipo, la caducidad y huellas. El nombre se registra en $QSYM_PRIVATE_NAMES para redact.sh.
set -euo pipefail
set +x
umask 077
HERE="$(cd "$(dirname "$0")" && pwd)"
cmd="${1:-}"

OSSL=/usr/bin/openssl
for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do [[ -x "$c" ]] && { OSSL="$c"; break; }; done
command -v "$OSSL" >/dev/null 2>&1 || OSSL=openssl
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a "$1" | cut -d' ' -f1; else "sha${1}sum" | cut -d' ' -f1; fi; }

# inspect_p12 <p12> <dir>: exactamente una identidad de distribución del equipo, vigente, cuya clave
# privada corresponde al certificado. Deja <dir>/leaf.pem, leaf.der y sha1 (sin la clave).
inspect_p12() {
  local p12="$1" out="$2" pass=APPLE_DIST_CERT_P12_PASSWORD team="${APPLE_TEAM_ID:-}"
  [[ -n "${APPLE_DIST_CERT_P12_PASSWORD:-}" ]] || { echo "❌ Falta la contraseña del .p12"; return 1; }
  [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo "❌ APPLE_TEAM_ID no válido"; return 1; }
  mkdir -p "$out"
  "$OSSL" pkcs12 -in "$p12" -passin "env:$pass" -noout >/dev/null 2>&1 \
    || { echo "❌ El .p12 no se puede abrir (contraseña o formato incorrectos)"; return 1; }
  "$OSSL" pkcs12 -in "$p12" -passin "env:$pass" -clcerts -nokeys 2>/dev/null \
    | "$OSSL" x509 -out "$out/leaf.pem" 2>/dev/null || { echo "❌ El .p12 no contiene un certificado"; return 1; }
  local nleaf nkey
  nleaf=$("$OSSL" pkcs12 -in "$p12" -passin "env:$pass" -clcerts -nokeys 2>/dev/null | grep -c 'BEGIN CERTIFICATE' || true)
  nkey=$("$OSSL" pkcs12 -in "$p12" -passin "env:$pass" -nocerts -nodes 2>/dev/null | grep -c 'BEGIN .*PRIVATE KEY' || true)
  [[ "$nleaf" == 1 && "$nkey" == 1 ]] || { echo "❌ El .p12 debe contener exactamente un certificado y una clave privada (hay $nleaf y $nkey)"; return 1; }
  "$OSSL" x509 -in "$out/leaf.pem" -outform DER -out "$out/leaf.der"
  local subj issuer text ok=0 kind=""
  subj=$("$OSSL" x509 -in "$out/leaf.pem" -noout -subject -nameopt RFC2253 2>/dev/null)
  issuer=$("$OSSL" x509 -in "$out/leaf.pem" -noout -issuer -nameopt RFC2253 2>/dev/null)
  text=$("$OSSL" x509 -in "$out/leaf.pem" -noout -text 2>/dev/null)
  case "$subj" in
    *"CN=Apple Distribution: "*) kind="Apple Distribution";;
    *"CN=iPhone Distribution: "*) kind="iPhone Distribution";;
  esac
  [[ -n "$kind" ]] && echo "✅ Certificado de tipo $kind" || { echo "❌ El certificado no es de distribución (Apple/iPhone Distribution)"; ok=1; }
  if grep -qE "(^|[,/ ])OU ?= ?$team(,|/|$| )" <<<"$subj" && grep -qE "\($team\)" <<<"$subj"; then echo "✅ Certificado del equipo $team"
  else echo "❌ El certificado no es del equipo $team"; ok=1; fi
  grep -q 'Apple Worldwide Developer Relations Certification Authority' <<<"$issuer" \
    && echo "✅ Emitido por Apple Worldwide Developer Relations" || { echo "❌ Emisor inesperado"; ok=1; }
  grep -qE '1\.2\.840\.113635\.100\.6\.1\.(7|4)([^0-9]|$)' <<<"$text" \
    && echo "✅ Extensión de distribución de Apple presente" || { echo "❌ Falta la extensión de distribución de Apple"; ok=1; }
  if "$OSSL" x509 -in "$out/leaf.pem" -noout -checkend 172800 >/dev/null 2>&1; then
    echo "✅ Vigente hasta $("$OSSL" x509 -in "$out/leaf.pem" -noout -enddate | cut -d= -f2)"
  else echo "❌ Certificado caducado o a menos de 2 días de caducar"; ok=1; fi
  # La clave privada (solo por tubería, nunca en disco sin cifrar) corresponde al certificado.
  local pc pk
  pc=$("$OSSL" x509 -in "$out/leaf.pem" -noout -pubkey | "$OSSL" pkey -pubin -outform DER 2>/dev/null | sha 256)
  pk=$("$OSSL" pkcs12 -in "$p12" -passin "env:$pass" -nocerts -nodes 2>/dev/null | "$OSSL" pkey -pubout -outform DER 2>/dev/null | sha 256)
  [[ -n "$pc" && "$pc" == "$pk" ]] && echo "✅ La clave privada corresponde al certificado" || { echo "❌ La clave privada NO corresponde al certificado"; ok=1; }
  "$OSSL" x509 -in "$out/leaf.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':' >"$out/sha1"
  echo "   huella SHA-1 del certificado: $(cat "$out/sha1")"
  # Nombre del titular solo al archivo privado del trabajo (para redact.sh).
  python3 "$HERE/cn-normalization.py" --register "$out/leaf.der" >/dev/null 2>&1 || true
  return $ok
}

case "$cmd" in
inspect-p12)
  inspect_p12 "${2:?p12}" "${3:?directorio}"
  ;;

install)
  [[ "$(uname -s)" == Darwin ]] || { echo "::error::Requiere macOS."; exit 1; }
  : "${RUNNER_TEMP:?}"
  [[ "${APPLE_TEAM_ID:-}" == DQ8GKWMTSV ]] || { echo "::error::Equipo de Apple inesperado."; exit 1; }
  [[ "${ASC_KEY_ID:-}" =~ ^[A-Z0-9]{10}$ && "${ASC_ISSUER_ID:-}" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "::error::Clave de API con formato no válido."; exit 1; }
  [[ -f "${ASC_KEY_PATH:-}" ]] || { echo "::error::Falta la clave .p8 de la sesión."; exit 1; }
  b64=$(printf '%s' "${APPLE_DIST_CERT_P12_BASE64:-}" | tr -d '\r\n\t ')
  [[ -n "$b64" ]] || { echo "::error::Falta el secreto APPLE_DIST_CERT_P12_BASE64 en el entorno testflight."; exit 1; }
  [[ -n "${APPLE_DIST_CERT_P12_PASSWORD:-}" ]] || { echo "::error::Falta el secreto APPLE_DIST_CERT_P12_PASSWORD en el entorno testflight."; exit 1; }
  [[ "$b64" =~ ^[A-Za-z0-9+/]+=*$ && ${#b64} -lt 40000 ]] || { echo "::error::APPLE_DIST_CERT_P12_BASE64 no es Base64 válido (no se muestra)."; exit 1; }
  STATE="$RUNNER_TEMP/qsym-signing"
  "$0" cleanup >/dev/null 2>&1 || true
  mkdir -p "$STATE"
  printf '%s' "$b64" | base64 --decode >"$STATE/identity.p12" 2>/dev/null || printf '%s' "$b64" | base64 -D >"$STATE/identity.p12"
  unset b64

  echo "== Identidad de firma (.p12 del entorno testflight)"
  inspect_p12 "$STATE/identity.p12" "$STATE" || { rm -f "$STATE/identity.p12"; echo "::error::El .p12 no supera las comprobaciones."; exit 1; }
  sha1=$(cat "$STATE/sha1")

  echo "== App Store Connect: certificado del equipo y perfil App Store de com.lfaz.qsym"
  OPENSSL="$OSSL" python3 "$HERE/asc-profile.py" "$STATE/leaf.der" "$STATE" || { rm -f "$STATE/identity.p12"; exit 1; }
  # shellcheck disable=SC1091
  source "$STATE/profile.env"
  [[ "$QSYM_PROFILE_UUID" =~ ^[0-9A-Fa-f-]{36}$ ]] || { echo "::error::UUID de perfil no válido."; exit 1; }

  echo "== Perfil: comprobación de su contenido"
  security cms -D -i "$STATE/profile.mobileprovision" >"$STATE/profile.plist" 2>/dev/null || { echo "::error::Perfil ilegible."; exit 1; }
  TEAM="$APPLE_TEAM_ID" UUID="$QSYM_PROFILE_UUID" D="$STATE" python3 - <<'PY'
import datetime, os, plistlib, sys
d, t = os.environ["D"], os.environ["TEAM"]
p = plistlib.load(open(f"{d}/profile.plist", "rb")); e = p.get("Entitlements", {}); ok = True
def check(c, good, bad):
    global ok
    print(f"{'✅ ' + good if c else '❌ ' + bad}"); ok = ok and bool(c)
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
exp = p.get("ExpirationDate")
check(p.get("UUID", "").lower() == os.environ["UUID"].lower(), "UUID coincide con App Store Connect", "UUID distinto")
check(t in p.get("TeamIdentifier", []), f"perfil del equipo {t}", "perfil de otro equipo")
check(e.get("application-identifier") == f"{t}.com.lfaz.qsym", "application-identifier = equipo.com.lfaz.qsym", "application-identifier inesperado")
check(not p.get("ProvisionedDevices") and not p.get("ProvisionsAllDevices"), "perfil de App Store (sin dispositivos)", "el perfil no es de App Store")
check(e.get("get-task-allow", False) is False, "sin get-task-allow", "get-task-allow activo")
check(isinstance(exp, datetime.datetime) and exp.replace(tzinfo=None) > now + datetime.timedelta(days=1), "perfil vigente", "perfil caducado")
check(open(f"{d}/leaf.der", "rb").read() in p.get("DeveloperCertificates", []), "el perfil incluye el certificado del .p12", "el perfil NO incluye el certificado")
sys.exit(0 if ok else 1)
PY
  for pd in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
    mkdir -p "$pd"; cp "$STATE/profile.mobileprovision" "$pd/$QSYM_PROFILE_UUID.mobileprovision"
    printf '%s\n' "$pd/$QSYM_PROFILE_UUID.mobileprovision" >>"$STATE/installed-profiles.txt"
  done
  echo "✅ Perfil instalado para Xcode"

  echo "== Llavero temporal"
  kc="$STATE/qsym-signing.keychain-db"; kcpw=$("$OSSL" rand -hex 32)
  security list-keychains -d user | sed -E 's/^[[:space:]]*"(.*)"[[:space:]]*$/\1/' >"$STATE/keychains.orig"
  security create-keychain -p "$kcpw" "$kc"
  security set-keychain-settings -lut 7200 "$kc"
  security unlock-keychain -p "$kcpw" "$kc"
  security import "$STATE/identity.p12" -k "$kc" -f pkcs12 -P "$APPLE_DIST_CERT_P12_PASSWORD" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null 2>&1 || { rm -f "$STATE/identity.p12"; echo "::error::No se pudo importar el .p12 en el llavero temporal."; exit 1; }
  rm -f "$STATE/identity.p12"   # el material de firma solo queda dentro del llavero temporal
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpw" "$kc" >/dev/null 2>&1 \
    || { echo "::error::No se pudo autorizar el uso de la clave por codesign."; exit 1; }
  orig=(); while IFS= read -r k; do [[ -n "$k" ]] && orig+=("$k"); done <"$STATE/keychains.orig"
  security list-keychains -d user -s "$kc" ${orig[@]+"${orig[@]}"}
  # Intermedio WWDR: si el sistema no lo tiene, se descarga de la URL de Apple del propio certificado.
  if ! security verify-cert -c "$STATE/leaf.der" -p codeSign >/dev/null 2>&1; then
    url=$("$OSSL" x509 -in "$STATE/leaf.pem" -noout -text | sed -n 's/.*CA Issuers - URI:\(http[^ ,]*\).*/\1/p' | head -1)
    [[ "$url" =~ ^https?://(certs|www)\.apple\.com/[A-Za-z0-9/._-]+$ ]] || { echo "::error::No hay intermedio WWDR ni URL de Apple válida."; exit 1; }
    curl -fsS --max-time 60 -o "$STATE/wwdr.der" "$url"
    security add-certificates -k "$kc" "$STATE/wwdr.der" >/dev/null 2>&1 || true
    echo "   intermedio WWDR añadido desde $url"
  fi
  security verify-cert -c "$STATE/leaf.der" -p codeSign >/dev/null 2>&1 \
    && echo "✅ Cadena de confianza válida para firma de código" || { echo "::error::La cadena del certificado no es válida."; exit 1; }
  ids=$(security find-identity -v -p codesigning "$kc" 2>/dev/null || true)
  [[ $(grep -cE '^ *[0-9]+\)' <<<"$ids" || true) -eq 1 ]] && grep -qi "$sha1" <<<"$ids" \
    && echo "✅ Llavero temporal con exactamente una identidad de firma (SHA-1 $sha1)" \
    || { echo "::error::El llavero temporal no contiene exactamente la identidad esperada."; exit 1; }
  unset kcpw
  {
    echo "QSYM_SIGNING_SHA1=$sha1"
    echo "QSYM_KEYCHAIN=$kc"
    cat "$STATE/profile.env"
  } >"$STATE/signing.env"
  ;;

cleanup)
  STATE="${RUNNER_TEMP:?}/qsym-signing"
  [[ -d "$STATE" ]] || { echo "Firma local: no hay material de firma que retirar."; exit 0; }
  kc="$STATE/qsym-signing.keychain-db"
  sha1=$(cat "$STATE/sha1" 2>/dev/null || true)
  if [[ -f "$STATE/keychains.orig" ]]; then
    orig=(); while IFS= read -r k; do [[ -n "$k" && "$k" != "$kc" ]] && orig+=("$k"); done <"$STATE/keychains.orig"
    security list-keychains -d user -s ${orig[@]+"${orig[@]}"} 2>/dev/null || true
  fi
  [[ -e "$kc" ]] && { security delete-keychain "$kc" 2>/dev/null || rm -f -- "$kc"; }
  if [[ -f "$STATE/installed-profiles.txt" ]]; then
    while IFS= read -r p; do [[ "$p" == *.mobileprovision ]] && rm -f -- "$p"; done <"$STATE/installed-profiles.txt"
  fi
  leftovers=0
  [[ -e "$kc" ]] && leftovers=1
  security list-keychains -d user 2>/dev/null | grep -q 'qsym-signing' && leftovers=1
  if [[ -n "$sha1" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -qi "$sha1"; then leftovers=1; fi
  if [[ -f "$STATE/installed-profiles.txt" ]]; then
    while IFS= read -r p; do [[ -e "$p" ]] && leftovers=1; done <"$STATE/installed-profiles.txt"
  fi
  rm -rf -- "$STATE"
  [[ -e "$STATE" ]] && leftovers=1
  if [[ $leftovers -eq 0 ]]; then echo "✅ Llavero temporal, identidad, perfil instalado y material de firma eliminados del runner."
  else echo "::error::Quedan restos del material de firma en el runner."; exit 1; fi
  ;;

*)
  echo "Uso: signing.sh install | cleanup | inspect-p12 <p12> <dir>"; exit 2 ;;
esac
