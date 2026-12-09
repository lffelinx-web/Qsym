#!/usr/bin/env bash
# Verificaciones de la distribución interna que la CI pública puede hacer SIN secretos.
set -euo pipefail
fail=0
ok()  { echo "✅ $1"; }
bad() { echo "❌ $1"; fail=1; }
wf=.github/workflows/distribute.yml

# Disparadores, entorno y permisos.
triggers=$(awk '/^on:/{f=1;next} f&&/^[^ ]/{f=0} f&&/^  [a-z_]+:/{gsub(/[ :]/,"");print}' "$wf")
[[ "$triggers" == "workflow_dispatch" ]] && ok "distribute.yml solo se lanza a mano" || bad "distribute.yml tiene disparadores: $triggers"
grep -q '^    environment: testflight$' "$wf" && ok "Secretos solo en el entorno protegido «testflight»" || bad "Falta environment: testflight"
grep -q "if: github.ref_type == 'tag' && startsWith(github.ref, 'refs/tags/first-connection/v')" "$wf" \
  && ! grep -q 'refs/tags/identity-preview' "$wf" \
  && ok "Solo se ejecuta desde etiquetas first-connection/v*" || bad "El workflow admite referencias que no son etiquetas autorizadas"
grep -q 'run: scripts/dist/verify-ref.sh' "$wf" && ok "Comprueba etiqueta y CI en verde antes de firmar" || bad "Falta verify-ref.sh"
perms=$(awk '/^permissions:/{f=1;next} f&&/^[^ ]/{f=0} f&&/^  [a-z-]+:/{print $1 $2}' "$wf" | tr '\n' ' ')
[[ "$perms" == "contents:read actions:read " ]] && ok "Permisos mínimos: $perms" || bad "Permisos inesperados: $perms"
grep -A5 '      variant:' "$wf" | grep -q 'default: diagnostics' && ok "Variante por defecto: diagnóstico (F0)" || bad "La variante por defecto no es diagnostics"

# Sin inyección: ninguna expresión ${{ … }} dentro de bloques «run:».
inj=$(awk -f scripts/ci/find-run-interpolation.awk "$wf" | grep '${{' || true)
[[ -z "$inj" ]] && ok "Ninguna entrada se interpola en órdenes de shell" || bad "Interpolación en run: $inj"

# Secretos: los cuatro de LF’AZ (Galería/Horizonte) + el plist de Firebase + la identidad de distribución (.p12).
secrets=$(grep -oE 'secrets\.[A-Z0-9_]+' "$wf" | sort -u | sed 's/secrets\.//' | tr '\n' ' ')
[[ "$secrets" == "APPLE_DIST_CERT_P12_BASE64 APPLE_DIST_CERT_P12_PASSWORD APPLE_TEAM_ID ASC_ISSUER_ID ASC_KEY_ID ASC_KEY_P8 QSYM_GOOGLE_SERVICE_INFO_BASE64 " ]] \
  && ok "Siete secretos (cuatro de LF’AZ + Firebase + .p12 y su contraseña): $secrets" || bad "Secretos inesperados: $secrets"

# Subida: doble condición (variable + frase de autorización) y nunca por defecto.
grep -q "if: inputs.authorization == 'UPLOAD_INTERNAL_TESTFLIGHT' && vars.APPLE_UPLOAD_ENABLED == 'true'" "$wf" \
  && ok "Subida con doble condición (APPLE_UPLOAD_ENABLED + UPLOAD_INTERNAL_TESTFLIGHT)" || bad "Subida sin doble condición"
grep -A4 '      authorization:' "$wf" | grep -q 'default: ""' && ok "Sin autorización por defecto" || bad "La autorización tiene valor por defecto"
grep -q 'path: build/dist/report/' "$wf" && ! grep -qE 'path: .*(\.ipa|xcarchive|qsym-ipa)' "$wf" \
  && ok "Solo se publica el informe; nunca el IPA" || bad "Se publicaría el IPA o el archivo"
grep -q 'secrets\.' .github/workflows/ci.yml && bad "ci.yml usa secretos" || ok "La CI pública no usa secretos"
grep -q 'destination</key><string>export' scripts/dist/archive.sh && ! grep -q 'destination</key><string>upload' scripts/dist/archive.sh \
  && ok "archive.sh solo exporta (nunca destination=upload)" || bad "archive.sh podría subir"

# Validación de entradas en los scripts (sin red ni secretos).
for s in scripts/dist/*.sh; do bash -n "$s" && ok "Sintaxis: $s" || bad "Sintaxis: $s"; done
vr() { GITHUB_REF="$1" GITHUB_REF_TYPE="$2" GITHUB_SHA=0000000 GITHUB_REPOSITORY=x/y scripts/dist/verify-ref.sh >/dev/null 2>&1; }
vr refs/heads/main branch && bad "verify-ref acepta una rama" || ok "verify-ref rechaza ramas"
vr refs/tags/v1 tag && bad "verify-ref acepta una etiqueta ajena" || ok "verify-ref rechaza etiquetas no autorizadas"
vr "refs/tags/first-connection/v1;x" tag && bad "verify-ref acepta una etiqueta malformada" || ok "verify-ref rechaza etiquetas malformadas"
vr refs/tags/identity-preview/v8 tag && bad "verify-ref acepta una etiqueta identity-preview (0.1.0)" || ok "verify-ref rechaza identity-preview/v* (solo first-connection/v* desde C5)"
# Caso positivo, con un «gh» simulado que informa de una CI con éxito: la etiqueta correcta sí pasa,
# y la misma etiqueta sin CI en verde no.
fakegh=$(mktemp -d); printf '%s\n' '#!/usr/bin/env bash' 'echo "${QSYM_FAKE_RUNS:-1}"' >"$fakegh/gh"; chmod +x "$fakegh/gh"
PATH="$fakegh:$PATH" vr refs/tags/first-connection/v1 tag && ok "verify-ref acepta first-connection/v1 con la CI en verde" || bad "verify-ref rechaza first-connection/v1 con la CI en verde"
QSYM_FAKE_RUNS=0 PATH="$fakegh:$PATH" vr refs/tags/first-connection/v1 tag && bad "verify-ref acepta un commit sin CI en verde" || ok "verify-ref rechaza first-connection/v1 sin CI en verde"
rm -rf "$fakegh"
for n in 0 10000 '1;id' '$(id)' '-1' '' '01'; do
  BUILD_NUMBER="$n" VARIANT=diagnostics APPLE_TEAM_ID=DQ8GKWMTSV ASC_KEY_ID=ABCDEFGHIJ ASC_ISSUER_ID=00000000-0000-0000-0000-000000000000 \
    ASC_KEY_P8=x RUNNER_TEMP="$(mktemp -d)" scripts/dist/archive.sh >/dev/null 2>&1 \
    && bad "archive.sh acepta el número de compilación «${n}»" || true
done
ok "archive.sh rechaza números de compilación no válidos (0, 10000, inyección, vacío, ceros a la izquierda)"
BUILD_NUMBER=1 VARIANT='diagnostics;id' APPLE_TEAM_ID=DQ8GKWMTSV RUNNER_TEMP="$(mktemp -d)" scripts/dist/archive.sh >/dev/null 2>&1 \
  && bad "archive.sh acepta una variante no válida" || ok "archive.sh rechaza variantes no válidas"
BUILD_NUMBER=1 VARIANT=diagnostics APPLE_TEAM_ID=OTRO000000 RUNNER_TEMP="$(mktemp -d)" scripts/dist/archive.sh >/dev/null 2>&1 \
  && bad "archive.sh acepta otro equipo" || ok "archive.sh solo admite el equipo DQ8GKWMTSV"
UPLOAD_ENABLED=true UPLOAD_AUTHORIZATION=si scripts/dist/upload.sh >/dev/null 2>&1 \
  && bad "upload.sh sube sin la frase de autorización" || ok "upload.sh exige UPLOAD_INTERNAL_TESTFLIGHT"
UPLOAD_ENABLED=false UPLOAD_AUTHORIZATION=UPLOAD_INTERNAL_TESTFLIGHT scripts/dist/upload.sh >/dev/null 2>&1 \
  && bad "upload.sh sube con APPLE_UPLOAD_ENABLED distinto de true" || ok "upload.sh exige APPLE_UPLOAD_ENABLED=true"

# Verificación por binario y validación previa de Apple (corrección del ITMS-90035).
grep -qF '"$INSPECT" "$app" distribution "$APPLE_TEAM_ID"' scripts/dist/archive.sh && grep -qF 'INSPECT="$HERE/inspect-signatures.sh"' scripts/dist/archive.sh && ok "archive.sh verifica cada binario Mach-O (modo distribution)" || bad "archive.sh no verifica cada binario"
grep -q 'altool --validate-app' scripts/dist/archive.sh && ok "archive.sh valida siempre el IPA con Apple antes de una posible subida" || bad "Falta la validación de Apple"
grep -q 'apple_validation":true' scripts/dist/upload.sh && ok "upload.sh solo sube un IPA validado por Apple con la misma huella" || bad "upload.sh no exige la validación de Apple"
grep -q 'CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES' scripts/dist/archive.sh && ok "El candidato se archiva con firma ad hoc" || bad "El candidato no se archiva con firma ad hoc"

# Firma local (informe F0 §12): llavero temporal, perfil App Store, sin firma en la nube y limpieza siempre.
grep -A5 '      signing_mode:' "$wf" | grep -q 'default: local' && ok "Firma local por defecto (signing_mode=local)" || bad "La firma por defecto no es local"
grep -q 'EXPORT_AUTH=()   # sin -allowProvisioningUpdates' scripts/dist/archive.sh && grep -q 'signingStyle</key><string>manual' scripts/dist/archive.sh \
  && ok "Exportación local manual, sin -allowProvisioningUpdates (Apple no firma en la nube)" || bad "La exportación local podría usar la firma en la nube"
grep -q '"\$SIGNING" cleanup' scripts/dist/archive.sh && grep -q 'scripts/dist/signing.sh cleanup || fallo=1' "$wf" \
  && ok "El llavero temporal y el material de firma se eliminan siempre (archive.sh y paso always())" || bad "Falta la limpieza del material de firma"
grep -nE 'echo[^#]*\$(subj|text|ids)' scripts/dist/signing.sh >/dev/null && bad "signing.sh imprime el sujeto del certificado" \
  || ok "signing.sh nunca imprime el sujeto del certificado ni las identidades del llavero"
grep -qE 'displayName|cert\["attributes"\]\.get\("name"' scripts/dist/asc-profile.py && bad "asc-profile.py podría imprimir el nombre del certificado" \
  || ok "asc-profile.py no lee el nombre del certificado de App Store Connect"
grep -qE '"(DELETE|PATCH)"' scripts/dist/asc-profile.py && bad "asc-profile.py modifica o borra recursos de Apple" \
  || ok "asc-profile.py solo consulta y, si falta, crea el perfil (nunca modifica ni borra)"
if python3 - <<'PY'
import importlib.util as u
s = u.spec_from_file_location("asc", "scripts/dist/asc-profile.py"); m = u.module_from_spec(s); s.loader.exec_module(m)
r = bytes([0x00, 0x80] + [1] * 31); s_ = bytes([2] * 31)
der = bytes([0x30, 4 + len(r) + len(s_), 0x02, len(r)]) + r + bytes([0x02, len(s_)]) + s_
raw = m.der_to_raw(der)
assert len(raw) == 64 and raw[:32] == r[1:] and raw[32:] == b"\x00" + s_, raw.hex()
PY
then ok "asc-profile.py convierte la firma ECDSA DER a ES256 (r||s de 32 bytes)"; else bad "Conversión DER→ES256 incorrecta"; fi
# curl real contra un puerto cerrado: con los corchetes de filter[...] debe llegar a conectar (código 7),
# no abortar por rangos de URL (código 3, ejecución 47889766579).
if python3 - <<'PY'
import importlib.util as u
s = u.spec_from_file_location("asc", "scripts/dist/asc-profile.py"); m = u.module_from_spec(s); s.loader.exec_module(m)
m.API = "http://127.0.0.1:9"; m.token = lambda: "TOKEN-DE-PRUEBA"
try:
    m.api("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=200")
    raise SystemExit("sin error")
except SystemExit as e:
    msg = str(e)
assert "curl 7" in msg and "curl 3" not in msg and "TOKEN-DE-PRUEBA" not in msg, msg
PY
then ok "asc-profile.py envía URLs con filter[...] sin que curl las tome como rangos (-g)"; else bad "curl interpreta filter[...] como rangos de URL"; fi
# Reutilización de perfiles por su CONTENIDO (no por la relación de certificados, 404 en perfiles
# gestionados; ejecución 47901172268): certificado, equipo, bundle exacto, sin dispositivos ni depuración.
if python3 - <<'PY'
import base64, importlib.util as u, plistlib
s = u.spec_from_file_location("asc", "scripts/dist/asc-profile.py"); m = u.module_from_spec(s); s.loader.exec_module(m)
T, leaf, other = "DQ8GKWMTSV", b"\x30\x82LEAF", b"\x30\x82OTRO"
def prof(certs=(leaf,), team=T, app=f"DQ8GKWMTSV.{m.BUNDLE}", devices=None, debug=False):
    pl = {"DeveloperCertificates": list(certs), "TeamIdentifier": [team],
          "Entitlements": {"application-identifier": app, "get-task-allow": debug}}
    if devices: pl["ProvisionedDevices"] = devices
    return base64.b64encode(b"\x30\x80CMS" + plistlib.dumps(pl) + b"\x00firma")
assert m.profile_matches(prof(), leaf, T)
assert not m.profile_matches(prof(certs=(other,)), leaf, T)
assert not m.profile_matches(prof(team="ABCDEFGHIJ"), leaf, T)
assert not m.profile_matches(prof(app="DQ8GKWMTSV.*"), leaf, T)
assert not m.profile_matches(prof(app="DQ8GKWMTSV.com.lfaz.galeria"), leaf, T)
assert not m.profile_matches(prof(devices=["0000"]), leaf, T)
assert not m.profile_matches(prof(debug=True), leaf, T)
assert not m.profile_matches(base64.b64encode(b"basura"), leaf, T) and not m.profile_matches(None, leaf, T)
assert m.is_managed("iOS Team Store Provisioning Profile: com.lfaz.qsym") and m.is_managed("XC iOS: com.lfaz.qsym")
assert not m.is_managed("QSym App Store CI KU44C648PA 20261207")
PY
then ok "asc-profile.py reutiliza solo perfiles propios cuyo contenido incluye el certificado, el equipo y com.lfaz.qsym"
else bad "Selección de perfil App Store incorrecta"; fi
sx=$(mktemp -d)
RUNNER_TEMP="$sx" scripts/dist/signing.sh cleanup >/dev/null && ok "signing.sh cleanup es idempotente sin material de firma" || bad "signing.sh cleanup falla sin estado"
: >"$sx/k.p8"
for p12 in '' '@@no-base64@@'; do
  RUNNER_TEMP="$sx" APPLE_TEAM_ID=DQ8GKWMTSV ASC_KEY_ID=ABCDEFGHIJ ASC_ISSUER_ID=00000000-0000-0000-0000-000000000000 ASC_KEY_PATH="$sx/k.p8" \
    APPLE_DIST_CERT_P12_BASE64="$p12" APPLE_DIST_CERT_P12_PASSWORD=x scripts/dist/signing.sh install >/dev/null 2>&1 \
    && bad "signing.sh acepta un .p12 vacío o no Base64" || true
done
[[ ! -e "$sx/qsym-signing" ]] && ok "signing.sh rechaza un .p12 ausente o no Base64 antes de tocar el llavero" || bad "signing.sh creó estado con entradas no válidas"
RUNNER_TEMP="$sx" APPLE_TEAM_ID=OTRO000000 scripts/dist/signing.sh install >/dev/null 2>&1 && bad "signing.sh acepta otro equipo" || ok "signing.sh solo admite el equipo DQ8GKWMTSV"
# .p12 FICTICIO (emisor y extensión imitados, nombre con tildes): comprobaciones locales y privacidad.
o3s=""; for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do [[ -x "$c" ]] && o3s="$c" && break; done
if [[ -n "$o3s" ]]; then
  fx="$sx/fx"; mkdir -p "$fx"
  "$o3s" req -x509 -newkey rsa:2048 -nodes -keyout "$fx/ca.key" -out "$fx/ca.pem" -days 2 \
    -subj "/CN=Apple Worldwide Developer Relations Certification Authority/OU=G3/O=Apple Inc./C=US" 2>/dev/null
  "$o3s" req -new -newkey rsa:2048 -nodes -keyout "$fx/leaf.key" -out "$fx/leaf.csr" -utf8 \
    -subj "/UID=ABCDEFGHIJ/CN=Apple Distribution: Zoë Ñúñez Ficticio (ABCDEFGHIJ)/OU=ABCDEFGHIJ/O=Zoë Ñúñez Ficticio/C=MX" 2>/dev/null
  printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=codeSigning\n1.2.840.113635.100.6.1.7=critical,DER:0500\n' >"$fx/ext.cnf"
  "$o3s" x509 -req -in "$fx/leaf.csr" -CA "$fx/ca.pem" -CAkey "$fx/ca.key" -CAcreateserial -days 30 -extfile "$fx/ext.cnf" -out "$fx/leaf.pem" 2>/dev/null
  P12PW=ficticia "$o3s" pkcs12 -export -inkey "$fx/leaf.key" -in "$fx/leaf.pem" -name QSym -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES \
    -macalg sha1 -passout env:P12PW -out "$fx/id.p12"
  sp() { APPLE_DIST_CERT_P12_PASSWORD="$1" APPLE_TEAM_ID="$2" QSYM_PRIVATE_NAMES="$fx/names" scripts/dist/signing.sh inspect-p12 "$fx/id.p12" "$fx/o-$2-$1" 2>&1; }
  o1=$(sp ficticia ABCDEFGHIJ) && ok "signing.sh acepta un .p12 de distribución coherente (equipo, emisor, extensión, vigencia, clave)" || { bad "signing.sh rechaza un .p12 coherente"; echo "$o1"; }
  o2=$(sp ficticia DQ8GKWMTSV) && bad "signing.sh acepta un certificado de otro equipo" || ok "signing.sh rechaza un certificado de otro equipo"
  o3o=$(sp otra ABCDEFGHIJ) && bad "signing.sh acepta una contraseña errónea" || ok "signing.sh rechaza una contraseña errónea"
  grep -qE 'Zo|ez Fic|Ficticio' <<<"$o1$o2$o3o" && bad "signing.sh publica el nombre del titular" || ok "signing.sh no publica el nombre del titular"
  grep -q 'Ficticio' "$fx/names" 2>/dev/null && ok "signing.sh registra el nombre (NFC/NFD) solo en el archivo privado para redact.sh" \
    || bad "signing.sh no registra el nombre privado"
else
  echo "⚠️ Sin OpenSSL 3: no se prueba signing.sh con un .p12 ficticio"
fi
rm -rf -- "$sx"
grep -q 'destination</key><string>upload' scripts/dist/archive.sh && bad "archive.sh podría subir" || true

# Nombre de la persona titular del certificado: oculto en informes y registros públicos.
grep -nE 'echo[^#]*\$\{?authority' scripts/dist/archive.sh >/dev/null && bad "archive.sh imprime la autoridad del certificado" \
  || ok "archive.sh valida la autoridad sin imprimirla"
grep -q 'scripts/dist/redact.sh --files build/dist/report' "$wf" && ok "El informe se redacta siempre antes de publicarse" || bad "El informe público no se redacta"
grep -q 'redact.sh' scripts/dist/upload.sh && ok "upload.log se redacta" || bad "upload.log no se redacta"
sample=$'Authority=Apple Distribution: Ana María Núñez-Pérez (DQ8GKWMTSV)\nSigning Identity: "iPhone Distribution: Nn O\'Brien (ABCDEFGHIJ)"\nApple Development: X Y (1234567890) · Developer ID Application: Zoë (ZZZZZZZZZZ)\nPerfil: iOS Team Store Provisioning Profile: com.lfaz.qsym'
out=$(printf '%s\n' "$sample" | scripts/dist/redact.sh)
if grep -qE 'Ana|Núñez|O.Brien|X Y|Zoë' <<<"$out" || [[ $(grep -c '\[titular oculto\]' <<<"$out") -ne 3 ]] || ! grep -q 'Provisioning Profile: com.lfaz.qsym' <<<"$out"; then
  bad "redact.sh no oculta todos los titulares (sed de este sistema)"; echo "$out"
else ok "redact.sh oculta los titulares con el sed de macOS (nombres con «n», tildes y apóstrofos)"; fi
mail=$(printf '%s\n' 'cuenta ana.nunez+qa@ejemplo.com.mx y designated => certificate leaf[subject.CN] = "Apple Distribution: Ana Núñez (DQ8GKWMTSV)"' | scripts/dist/redact.sh)
grep -qE '@|Ana' <<<"$mail" && bad "redact.sh no oculta correos o el titular dentro del requisito designado" \
  || ok "redact.sh oculta correos y el titular dentro del requisito designado (DR)"
# Comparación NFC/NFD del CN (hipótesis del foro 855975 / FB24633162) con un certificado FICTICIO.
o3=""; for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do [[ -x "$c" ]] && o3="$c" && break; done
if [[ -n "$o3" ]] && command -v python3 >/dev/null; then
  nt=$(mktemp -d)
  cn_nfc=$(python3 -c 'import unicodedata;print(unicodedata.normalize("NFC","Apple Distribution: Zoë Ñúñez Ficticio (ABCDEFGHIJ)"))')
  "$o3" req -x509 -newkey rsa:2048 -nodes -keyout "$nt/k" -outform DER -out "$nt/cert0" -days 1 -utf8 -subj "/CN=$cn_nfc/OU=ABCDEFGHIJ" 2>/dev/null
  hex() { python3 -c 'import sys,unicodedata;print(unicodedata.normalize(sys.argv[1],sys.argv[2]).encode().hex())' "$1" "$cn_nfc"; }
  printf 'designated => anchor apple generic and certificate leaf[subject.CN] = 0x%s\n' "$(hex NFD)" >"$nt/dr-nfd.txt"
  printf 'designated => anchor apple generic and certificate leaf[subject.CN] = 0x%s\n' "$(hex NFC)" >"$nt/dr-nfc.txt"
  r_nfd=$(python3 scripts/dist/cn-normalization.py "$nt/cert0" "$nt/dr-nfd.txt")
  r_nfc=$(python3 scripts/dist/cn-normalization.py "$nt/cert0" "$nt/dr-nfc.txt")
  grep -q 'VEREDICTO=nfc-cert-nfd-dr' <<<"$r_nfd" && grep -q 'VEREDICTO=coinciden' <<<"$r_nfc" \
    && ok "cn-normalization.py detecta CN del certificado en NFC frente a DR en NFD (y coincidencia en NFC)" \
    || { bad "cn-normalization.py no distingue NFC/NFD"; echo "$r_nfd"; echo "$r_nfc"; }
  if grep -qiE 'Zo|ez|Ficticio|[0-9a-f]{16}' <<<"$r_nfd$r_nfc"; then bad "cn-normalization.py publica el nombre o su hexadecimal"
  else ok "cn-normalization.py no publica el nombre, sus bytes ni su hexadecimal"; fi
  rm -rf -- "$nt"
else
  echo "⚠️ Sin OpenSSL 3 o Python 3: no se prueba cn-normalization.py"
fi
# Barrera de nombres privados: sustitución literal en NFC y NFD (p. ej., como nombre de equipo).
if command -v python3 >/dev/null; then
  pn=$(mktemp -d)
  python3 -c 'import unicodedata as u; n="Zoë Ñúñez Ficticio"; open("'"$pn"'/names","w").write(u.normalize("NFC",n)+"\n"+u.normalize("NFD",n)+"\n")'
  python3 -c 'import unicodedata as u; n="Zoë Ñúñez Ficticio"; open("'"$pn"'/log.txt","w").write("teamName = "+u.normalize("NFD",n)+"\nprovider: "+u.normalize("NFC",n)+" ok\n")'
  QSYM_PRIVATE_NAMES="$pn/names" scripts/dist/redact.sh --files "$pn/rep" >/dev/null 2>&1 || true
  mkdir -p "$pn/rep"; cp "$pn/log.txt" "$pn/rep/"
  QSYM_PRIVATE_NAMES="$pn/names" scripts/dist/redact.sh --files "$pn/rep" >/dev/null
  if [[ -f "$pn/rep/log.txt" ]] && ! grep -qE 'Zo|Ficticio' "$pn/rep/log.txt" && [[ $(grep -c '\[titular oculto\]' "$pn/rep/log.txt") -eq 2 ]]; then
    ok "redact.sh elimina el nombre del titular en NFC y NFD aunque no lleve el formato de identidad"
  else bad "redact.sh no elimina el nombre privado"; fi
  rm -rf -- "$pn"
fi
rd=$(mktemp -d); printf '%s\n' "$sample" >"$rd/verification.txt"; printf 'binario\0Apple Distribution: Ana (DQ8GKWMTSV)' >"$rd/x.bin"
scripts/dist/redact.sh --files "$rd"
grep -q 'Ana' "$rd/verification.txt" && bad "redact.sh --files no reescribe los informes" || ok "redact.sh --files reescribe los informes de texto"
rm -rf -- "$rd"

# Validación del plist de Firebase con valores ficticios.
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mk() {
  /usr/libexec/PlistBuddy -c "Add :GOOGLE_APP_ID string 1:111111111111:ios:aaaaaaaaaaaaaaaa" \
    -c "Add :GCM_SENDER_ID string 111111111111" -c "Add :API_KEY string ficticia" \
    -c "Add :PROJECT_ID string $1" -c "Add :BUNDLE_ID string $2" "$tmp/$1-$2.plist" >/dev/null
  echo "$tmp/$1-$2.plist"
}
scripts/dist/firebase-config.sh verify "$(mk lfaz-qsym-dev com.lfaz.qsym)" >/dev/null && ok "Plist de lfaz-qsym-dev aceptado" || bad "Plist correcto rechazado"
scripts/dist/firebase-config.sh verify "$(mk otro-proyecto com.lfaz.qsym)" >/dev/null 2>&1 && bad "Plist de otro proyecto aceptado" || ok "Plist de otro proyecto rechazado"
scripts/dist/firebase-config.sh verify "$(mk lfaz-qsym-dev lfaz.isocaus.lab)" >/dev/null 2>&1 && bad "Plist de otra app aceptado" || ok "Plist de otra app rechazado"
git check-ignore -q QSym/GoogleService-Info.plist && ok "QSym/GoogleService-Info.plist está en .gitignore" || bad "GoogleService-Info.plist no está ignorado"
exit $fail
