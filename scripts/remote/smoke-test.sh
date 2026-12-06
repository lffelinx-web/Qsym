#!/usr/bin/env bash
# Pruebas de humo POSTERIORES al despliegue de reglas en lfaz-qsym-dev.
# PREPARADO, NO EJECUTADO: requiere aprobación explícita de LF’AZ (docs/DEPLOYMENT-RULES-PLAN.md).
#
# Uso: scripts/remote/smoke-test.sh <ruta a GoogleService-Info.plist> [--expect identity|deny-all]
# - Lee la clave del plist; nunca imprime claves ni tokens.
# - Crea UNA cuenta anónima de prueba y, en modo «identity», UNA identidad de humo con
#   un nombre de usuario «smoke_<aleatorio>». No borra nada.
set -uo pipefail
plist="${1:?ruta al plist}"
expect="${3:-identity}"; [[ "${2:-}" == "--expect" ]] || expect="identity"
val() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$plist"; }
KEY=$(val API_KEY); PROJECT=$(val PROJECT_ID); BUNDLE=$(val BUNDLE_ID)
[[ "$PROJECT" == "lfaz-qsym-dev" ]] || { echo "Proyecto inesperado: $PROJECT"; exit 2; }
BASE="https://firestore.googleapis.com/v1/projects/$PROJECT/databases/(default)/documents"
pass=0; fail=0
check() { # nombre, esperado, obtenido
  if [[ "$3" =~ ^($2)$ ]]; then echo "✅ $1 → $3"; pass=$((pass+1)); else echo "❌ $1 → $3 (esperado $2)"; fail=$((fail+1)); fi
}
http() { curl -sS -m 20 -o /tmp/qsym-smoke -w '%{http_code}' "$@"; }

# 1. Sin sesión: todo denegado.
check "Lectura de perfil sin sesión" 403 "$(http "$BASE/profiles/0000000000000000")"
check "Listado de perfiles sin sesión" 403 "$(http "$BASE/profiles")"

# 2. Sesión anónima.
code=$(http -X POST "https://identitytoolkit.googleapis.com/v1/accounts:signUp" -H "X-Goog-Api-Key: $KEY" \
  -H "X-Ios-Bundle-Identifier: $BUNDLE" -H 'Content-Type: application/json' -d '{"returnSecureToken":true}')
TOKEN=$(sed -nE 's/.*"idToken": "([^"]+)".*/\1/p' /tmp/qsym-smoke); UID_=$(sed -nE 's/.*"localId": "([^"]+)".*/\1/p' /tmp/qsym-smoke)
check "Alta anónima" 200 "$code"
AUTH=(-H "Authorization: Bearer $TOKEN")

if [[ "$expect" == "deny-all" ]]; then
  check "Lectura autenticada (denegación total)" 403 "$(http "${AUTH[@]}" "$BASE/profiles/0000000000000000")"
else
  # 3. Con las reglas de identidad: get permitido (404 = no existe), list denegado, asociación ajena denegada.
  check "Lectura exacta autenticada de perfil inexistente" 404 "$(http "${AUTH[@]}" "$BASE/profiles/0000000000000000")"
  check "Listado autenticado de perfiles" 403 "$(http "${AUTH[@]}" "$BASE/profiles")"
  check "Lectura de asociación ajena" 403 "$(http "${AUTH[@]}" "$BASE/accounts/otro-uid-inexistente")"
  check "Escritura parcial (solo reserva)" 403 "$(http "${AUTH[@]}" -X PATCH -H 'Content-Type: application/json' \
    -d '{"fields":{"qsymId":{"stringValue":"0000000000000000"}}}' "$BASE/usernames/smoke_parcial")"
  # 4. Registro completo y atómico de una identidad de humo (commit con tres escrituras).
  ID=$(LC_ALL=C tr -dc '0-9A-HJKMNP-TV-Z' </dev/urandom | head -c16); NAME="smoke_$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom | head -c8)"
  body=$(cat <<JSON
{"writes":[
 {"update":{"name":"projects/$PROJECT/databases/(default)/documents/accounts/$UID_","fields":{"qsymId":{"stringValue":"$ID"}}},"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}],"currentDocument":{"exists":false}},
 {"update":{"name":"projects/$PROJECT/databases/(default)/documents/profiles/$ID","fields":{"qsymId":{"stringValue":"$ID"},"username":{"stringValue":"$NAME"},"displayName":{"stringValue":"Smoke Test"}}},"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}],"currentDocument":{"exists":false}},
 {"update":{"name":"projects/$PROJECT/databases/(default)/documents/usernames/$NAME","fields":{"qsymId":{"stringValue":"$ID"}}},"currentDocument":{"exists":false}}
]}
JSON
)
  check "Registro atómico de identidad de humo" 200 "$(http "${AUTH[@]}" -X POST -H 'Content-Type: application/json' -d "$body" "https://firestore.googleapis.com/v1/projects/$PROJECT/databases/(default)/documents:commit")"
  check "Búsqueda exacta por nombre de usuario" 200 "$(http "${AUTH[@]}" "$BASE/usernames/$NAME")"
  check "Segundo registro con la misma sesión (rechazado)" "403|400|409" "$(http "${AUTH[@]}" -X POST -H 'Content-Type: application/json' -d "${body//$NAME/${NAME}x}" "https://firestore.googleapis.com/v1/projects/$PROJECT/databases/(default)/documents:commit")"
  echo "Identidad de humo: $ID @$NAME (cuenta ${UID_:0:6}…)"
fi
rm -f /tmp/qsym-smoke
echo "Resultado: $pass correctas, $fail fallidas · $(date -u +%Y-%m-%dT%H:%M:%SZ)"
[[ $fail -eq 0 ]]
