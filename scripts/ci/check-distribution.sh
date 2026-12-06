#!/usr/bin/env bash
# Verificaciones de la distribución interna que la CI pública puede hacer SIN secretos:
# - el workflow de distribución solo se lanza a mano, usa el entorno protegido y no sube por defecto;
# - la CI pública no usa secretos;
# - los scripts de distribución son sintácticamente válidos;
# - la validación de GoogleService-Info.plist rechaza otros proyectos o apps (plists ficticios).
set -euo pipefail
fail=0
ok()  { echo "✅ $1"; }
bad() { echo "❌ $1"; fail=1; }
wf=.github/workflows/distribute.yml

# Disparadores: solo workflow_dispatch.
triggers=$(awk '/^on:/{f=1;next} f&&/^[^ ]/{f=0} f&&/^  [a-z_]+:/{gsub(/[ :]/,"");print}' "$wf")
[[ "$triggers" == "workflow_dispatch" ]] && ok "distribute.yml solo se lanza a mano" || bad "distribute.yml tiene disparadores: $triggers"
grep -q '^    environment: testflight$' "$wf" && ok "Secretos solo en el entorno protegido «testflight»" || bad "Falta environment: testflight"
grep -q "upload_to_testflight && vars.QSYM_TESTFLIGHT_UPLOAD_AUTHORIZED == 'true'" "$wf" \
  && ok "Subida a TestFlight con doble condición (entrada + variable de autorización)" || bad "Subida sin doble condición"
grep -A4 'upload_to_testflight:' "$wf" | grep -q 'default: false' \
  && ok "Subida desactivada por defecto" || bad "La subida no está desactivada por defecto"
grep -qE 'path: build/dist/(export|QSym\.xcarchive)' "$wf" && bad "Se publica el IPA o el archivo" || ok "El IPA y el archivo no se publican como artefacto"
grep -q 'secrets\.' .github/workflows/ci.yml && bad "ci.yml usa secretos" || ok "La CI pública no usa secretos"

grep -q "if: github.ref_type == 'tag' && startsWith(github.ref, 'refs/tags/identity-preview/v')" "$wf" \
  && ok "Solo se ejecuta desde etiquetas identity-preview/v*" || bad "El workflow admite referencias que no son etiquetas autorizadas"
grep -q 'run: scripts/dist/verify-ref.sh' "$wf" && ok "Comprueba etiqueta y CI en verde antes de firmar" || bad "Falta verify-ref.sh"
grep -A4 '      variant:' "$wf" | grep -q 'default: diagnostics' && ok "Variante por defecto: diagnóstico (F0)" || bad "La variante por defecto no es diagnostics"
perms=$(awk '/^permissions:/{f=1;next} f&&/^[^ ]/{f=0} f&&/^  [a-z-]+:/{print $1 $2}' "$wf" | tr '\n' ' ')
[[ "$perms" == "contents:read actions:read " ]] && ok "Permisos mínimos: $perms" || bad "Permisos inesperados: $perms"
# verify-ref.sh rechaza ramas y etiquetas no autorizadas antes de cualquier consulta.
vr() { GITHUB_REF="$1" GITHUB_REF_TYPE="$2" GITHUB_SHA=0000000 GITHUB_REPOSITORY=x/y scripts/dist/verify-ref.sh >/dev/null 2>&1; }
vr refs/heads/main branch && bad "verify-ref acepta una rama" || ok "verify-ref rechaza ramas"
vr refs/tags/v1 tag && bad "verify-ref acepta una etiqueta ajena" || ok "verify-ref rechaza etiquetas no autorizadas"
vr "refs/tags/identity-preview/v1;x" tag && bad "verify-ref acepta una etiqueta malformada" || ok "verify-ref rechaza etiquetas malformadas"

for s in scripts/dist/*.sh; do bash -n "$s" && ok "Sintaxis: $s" || bad "Sintaxis: $s"; done

# Validación del plist de Firebase con valores ficticios.
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mk() { # proyecto, bundle
  /usr/libexec/PlistBuddy -c "Add :GOOGLE_APP_ID string 1:111111111111:ios:aaaaaaaaaaaaaaaa" \
    -c "Add :GCM_SENDER_ID string 111111111111" -c "Add :API_KEY string ficticia" \
    -c "Add :PROJECT_ID string $1" -c "Add :BUNDLE_ID string $2" "$tmp/$1-$2.plist" >/dev/null
  echo "$tmp/$1-$2.plist"
}
scripts/dist/firebase-config.sh verify "$(mk lfaz-qsym-dev com.lfaz.qsym)" >/dev/null && ok "Plist de lfaz-qsym-dev aceptado" || bad "Plist correcto rechazado"
scripts/dist/firebase-config.sh verify "$(mk otro-proyecto com.lfaz.qsym)" >/dev/null 2>&1 && bad "Plist de otro proyecto aceptado" || ok "Plist de otro proyecto rechazado"
scripts/dist/firebase-config.sh verify "$(mk lfaz-qsym-dev com.lfaz.isocaus)" >/dev/null 2>&1 && bad "Plist de otra app aceptado" || ok "Plist de otra app rechazado"
# El .p12 que LF’AZ generará en Windows (OpenSSL 3, docs/INTERNAL-DISTRIBUTION-PLAN.md §4)
# debe poder importarse en un llavero de macOS. Se ensaya con un certificado autofirmado
# ficticio, los mismos parámetros y un llavero temporal.
openssl3=""
for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do [[ -x "$c" ]] && openssl3="$c" && break; done
if [[ -n "$openssl3" ]]; then
  "$openssl3" req -x509 -newkey rsa:2048 -nodes -keyout "$tmp/k.key" -out "$tmp/c.pem" -days 1 -subj "/CN=QSym ficticio" 2>/dev/null
  "$openssl3" pkcs12 -export -inkey "$tmp/k.key" -in "$tmp/c.pem" -out "$tmp/t.p12" -name "QSym ficticio" -passout pass:ficticia \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
  kc="$tmp/prueba.keychain-db"
  security create-keychain -p ficticia "$kc"
  if security import "$tmp/t.p12" -k "$kc" -P ficticia -T /usr/bin/codesign >/dev/null 2>&1 \
     && security find-certificate -c "QSym ficticio" "$kc" >/dev/null 2>&1; then
    ok "Un .p12 de OpenSSL $("$openssl3" version | cut -d' ' -f2) con los parámetros documentados se importa en macOS"
  else
    bad "El .p12 con los parámetros documentados no se importa en macOS"
  fi
  security delete-keychain "$kc" 2>/dev/null || true
else
  echo "⚠️ No hay OpenSSL 3 en el runner: no se ensaya la importación del .p12"
fi

git check-ignore -q QSym/GoogleService-Info.plist && ok "QSym/GoogleService-Info.plist está en .gitignore" || bad "GoogleService-Info.plist no está ignorado"
exit $fail
