#!/usr/bin/env bash
# Pruebas de humo de las reglas de Firestore en lfaz-qsym-dev (docs/DEPLOYMENT-RULES-PLAN.md).
# Solo se ejecutan contra el proyecto remoto con la aprobación explícita de LF’AZ.
#
# Uso:
#   scripts/remote/smoke-test.sh --self-test
#       Comprueba las herramientas y el manejo de archivos temporales. No usa la red.
#   scripts/remote/smoke-test.sh <ruta a GoogleService-Info.plist> --expect identity
#       Tras desplegar las reglas de identidad.
#   scripts/remote/smoke-test.sh <ruta a GoogleService-Info.plist> --expect deny-all
#       Tras revertir a denegación total.
#   scripts/remote/smoke-test.sh --emulator --expect identity|deny-all
#       Contra Firebase Emulator Suite (lo usa la CI; nunca contacta el proyecto remoto).
#
# Funciona en macOS, Linux y Windows (Git Bash, incluido con Git for Windows).
# - Nunca imprime la clave de API ni los tokens: viven solo en archivos temporales privados
#   (directorio único creado con mktemp y umask 077) que se borran siempre al salir,
#   también ante errores o Ctrl+C. No aparecen en la línea de órdenes de curl.
# - Crea UNA cuenta anónima de prueba y, en modo «identity», UNA identidad de humo
#   «smoke_<aleatorio>». No borra usuarios ni datos.
set -euo pipefail
umask 077

usage() { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

# --- Archivos temporales privados con limpieza garantizada -------------------------------
WORK=$(mktemp -d "${TMPDIR:-/tmp}/qsym-smoke.XXXXXXXXXX")
cleanup() { rm -rf -- "$WORK"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
chmod 700 "$WORK" 2>/dev/null || true
RESP="$WORK/response"      # cuerpo de la última respuesta (puede contener tokens)
KEY_H="$WORK/key.header"   # cabecera con la clave de API
AUTH_H="$WORK/auth.header" # cabecera con el token de la sesión anónima
: >"$RESP"

pass=0; fail=0
check() { # descripción, códigos esperados (regex), código obtenido
  if [[ "$3" =~ ^($2)$ ]]; then echo "✅ $1 → $3"; pass=$((pass+1)); else echo "❌ $1 → $3 (esperado $2)"; fail=$((fail+1)); fi
}
http() { curl -sS -m 20 -o "$RESP" -w '%{http_code}' "$@" || echo "000"; }
# Lectura ACOTADA de /dev/urandom: con SIGPIPE ignorado (p. ej. GitHub Actions), «tr < /dev/urandom | head»
# no termina nunca en macOS. 4 KiB dan cientos de caracteres válidos.
rand_chars() { { head -c 4096 /dev/urandom | LC_ALL=C tr -dc "$1" 2>/dev/null | head -c "$2"; } || true; }

if [[ "${1:-}" == "--self-test" ]]; then
  for tool in curl sed tr head date mktemp; do
    command -v "$tool" >/dev/null && check "Herramienta disponible: $tool" 0 0 || check "Herramienta disponible: $tool" 0 1
  done
  printf 'secreto' >"$KEY_H"
  [[ -d "$WORK" && -f "$KEY_H" ]] && check "Directorio temporal único creado" 0 0 || check "Directorio temporal único creado" 0 1
  mode=$(ls -ld "$WORK" | cut -c1-10)
  # En Windows (NTFS) los bits POSIX no aplican: el directorio queda en el perfil privado del usuario.
  [[ "$mode" == "drwx------" || "${OSTYPE:-}" == msys* || "${OSTYPE:-}" == cygwin* ]] \
    && check "Permisos del directorio temporal ($mode)" 0 0 || check "Permisos del directorio temporal ($mode)" 0 1
  ID=$(rand_chars '0-9A-HJKMNP-TV-Z' 16)
  [[ "$ID" =~ ^[0-9A-HJKMNP-TV-Z]{16}$ ]] && check "Generación de QSym ID aleatorio" 0 0 || check "Generación de QSym ID aleatorio" 0 1
  # «-H @archivo» (cabeceras desde archivo, fuera de la línea de órdenes) requiere curl ≥ 7.55.
  cv=$(curl --version | head -1 | cut -d' ' -f2); IFS=. read -r cmaj cmin _ <<<"$cv"
  (( cmaj > 7 || (cmaj == 7 && cmin >= 55) )) && check "curl $cv admite cabeceras desde archivo" 0 0 \
    || check "curl $cv admite cabeceras desde archivo" 0 1
  echo "Directorio temporal (se borrará al salir): $WORK"
  echo "Resultado: $pass correctas, $fail fallidas"
  [[ $fail -eq 0 ]]; exit
fi

target="${1:-}"
[[ "${2:-}" == "--expect" && "${3:-}" =~ ^(identity|deny-all)$ ]] || usage
expect="$3"

if [[ "$target" == "--emulator" ]]; then
  # Mismas comprobaciones contra Firebase Emulator Suite (proyecto demo-qsym, sin credenciales).
  # Lo usa la CI para validar este script y la configuración de reversión antes del despliegue.
  host="${QSYM_EMULATOR_HOST:-127.0.0.1}"
  PROJECT="demo-qsym"; BUNDLE="com.lfaz.qsym"
  printf 'X-Goog-Api-Key: demo\n' >"$KEY_H"
  FIRESTORE_URL="http://$host:8080/v1"
  SIGNUP_URL="http://$host:9099/identitytoolkit.googleapis.com/v1/accounts:signUp"
else
  plist="$target"; [[ -n "$plist" && -f "$plist" ]] || usage
  val() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$plist" | tr -d '\r'; }
  PROJECT=$(val PROJECT_ID); BUNDLE=$(val BUNDLE_ID)
  [[ "$PROJECT" == "lfaz-qsym-dev" ]] || { echo "Proyecto inesperado: $PROJECT"; exit 2; }
  printf 'X-Goog-Api-Key: %s\n' "$(val API_KEY)" >"$KEY_H"
  FIRESTORE_URL="https://firestore.googleapis.com/v1"
  SIGNUP_URL="https://identitytoolkit.googleapis.com/v1/accounts:signUp"
fi
echo "Destino: $PROJECT · modo esperado: $expect"

DB="projects/$PROJECT/databases/(default)"
BASE="$FIRESTORE_URL/$DB/documents"
COMMIT="$BASE:commit"
rand_id() { rand_chars '0-9A-HJKMNP-TV-Z' 16; }
rand_name() { echo "smoke_$(rand_chars 'a-z0-9' 8)"; }

# Registro completo (accounts + profiles + usernames) en un solo commit.
# $4 = "precondition" (como la app) o "overwrite" (sin precondición en accounts: debe impedirlo la regla).
registration() { # uid, qsymId, username, modo
  local acc_pre='"currentDocument":{"exists":false}'
  [[ "$4" == "overwrite" ]] && acc_pre='"currentDocument":{"exists":true}'
  cat <<JSON
{"writes":[
 {"update":{"name":"$DB/documents/accounts/$1","fields":{"qsymId":{"stringValue":"$2"}}},"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}],$acc_pre},
 {"update":{"name":"$DB/documents/profiles/$2","fields":{"qsymId":{"stringValue":"$2"},"username":{"stringValue":"$3"},"displayName":{"stringValue":"Smoke Test"}}},"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}],"currentDocument":{"exists":false}},
 {"update":{"name":"$DB/documents/usernames/$3","fields":{"qsymId":{"stringValue":"$2"}}},"currentDocument":{"exists":false}}
]}
JSON
}

# 1. Sin sesión: lectura, listado y escritura denegados (en ambos modos).
check "Sin sesión: lectura de perfil" 403 "$(http "$BASE/profiles/0000000000000000")"
check "Sin sesión: listado de perfiles" 403 "$(http "$BASE/profiles")"
check "Sin sesión: escritura de reserva" 403 "$(http -X PATCH -H 'Content-Type: application/json' \
  -d '{"fields":{"qsymId":{"stringValue":"0000000000000000"}}}' "$BASE/usernames/smoke_sin_sesion")"
check "Sin sesión: registro completo" 403 "$(http -X POST -H 'Content-Type: application/json' \
  -d "$(registration sin-sesion "$(rand_id)" "$(rand_name)" precondition)" "$COMMIT")"

# 2. Sesión anónima. Firebase Auth es independiente de las reglas de Firestore:
#    el alta anónima funciona también con denegación total.
code=$(http -X POST "$SIGNUP_URL" -H @"$KEY_H" \
  -H "X-Ios-Bundle-Identifier: $BUNDLE" -H 'Content-Type: application/json' -d '{"returnSecureToken":true}')
check "Alta anónima en Firebase Auth" 200 "$code"
UID_=$(sed -nE 's/.*"localId": *"([^"]+)".*/\1/p' "$RESP")
printf 'Authorization: Bearer %s\n' "$(sed -nE 's/.*"idToken": *"([^"]+)".*/\1/p' "$RESP")" >"$AUTH_H"
: >"$RESP"
[[ -n "$UID_" ]] || { echo "❌ No se obtuvo sesión anónima; se detiene."; exit 1; }

if [[ "$expect" == "deny-all" ]]; then
  # 3. Denegación total: la sesión válida no concede ningún acceso.
  check "Con sesión: lectura de perfil" 403 "$(http -H @"$AUTH_H" "$BASE/profiles/0000000000000000")"
  check "Con sesión: lectura de la propia asociación" 403 "$(http -H @"$AUTH_H" "$BASE/accounts/$UID_")"
  check "Con sesión: listado de perfiles" 403 "$(http -H @"$AUTH_H" "$BASE/profiles")"
  check "Con sesión: listado de reservas" 403 "$(http -H @"$AUTH_H" "$BASE/usernames")"
  check "Con sesión: escritura de reserva" 403 "$(http -H @"$AUTH_H" -X PATCH -H 'Content-Type: application/json' \
    -d '{"fields":{"qsymId":{"stringValue":"0000000000000000"}}}' "$BASE/usernames/smoke_denegado")"
  check "Con sesión: registro completo" 403 "$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' \
    -d "$(registration "$UID_" "$(rand_id)" "$(rand_name)" precondition)" "$COMMIT")"
  if [[ -n "${QSYM_SMOKE_KNOWN_USERNAME:-}" ]]; then
    check "Con sesión: identidad creada antes de la reversión (@$QSYM_SMOKE_KNOWN_USERNAME)" 403 \
      "$(http -H @"$AUTH_H" "$BASE/usernames/$QSYM_SMOKE_KNOWN_USERNAME")"
  fi
else
  # 3. Reglas de identidad: get permitido (404 = no existe), list denegado, ajeno denegado.
  check "Con sesión: lectura exacta de perfil inexistente" 404 "$(http -H @"$AUTH_H" "$BASE/profiles/0000000000000000")"
  check "Con sesión: listado de perfiles" 403 "$(http -H @"$AUTH_H" "$BASE/profiles")"
  check "Con sesión: lectura de asociación ajena" 403 "$(http -H @"$AUTH_H" "$BASE/accounts/otro-uid-inexistente")"
  check "Con sesión: escritura parcial (solo reserva)" 403 "$(http -H @"$AUTH_H" -X PATCH -H 'Content-Type: application/json' \
    -d '{"fields":{"qsymId":{"stringValue":"0000000000000000"}}}' "$BASE/usernames/smoke_parcial")"

  # 4. Registro atómico de una identidad de humo.
  ID=$(rand_id); NAME=$(rand_name)
  check "Registro atómico de identidad de humo" 200 "$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' \
    -d "$(registration "$UID_" "$ID" "$NAME" precondition)" "$COMMIT")"
  check "Búsqueda exacta por nombre de usuario" 200 "$(http -H @"$AUTH_H" "$BASE/usernames/$NAME")"

  # 5. Segundo registro con la MISMA sesión y un QSym ID y usuario DISTINTOS (ambos libres).
  #    Solo la asociación existente puede impedirlo.
  ID2=$(rand_id); NAME2=$(rand_name)
  check "Segundo registro, misma sesión, otro QSym ID (como la app)" "400|403|409" "$(http -H @"$AUTH_H" -X POST \
    -H 'Content-Type: application/json' -d "$(registration "$UID_" "$ID2" "$NAME2" precondition)" "$COMMIT")"
  check "Segundo registro, misma sesión, otro QSym ID (sobrescribiendo la asociación)" 403 "$(http -H @"$AUTH_H" -X POST \
    -H 'Content-Type: application/json' -d "$(registration "$UID_" "$ID2" "$NAME2" overwrite)" "$COMMIT")"
  check "No quedó perfil del segundo registro" 404 "$(http -H @"$AUTH_H" "$BASE/profiles/$ID2")"
  check "No quedó reserva del segundo registro" 404 "$(http -H @"$AUTH_H" "$BASE/usernames/$NAME2")"
  code=$(http -H @"$AUTH_H" "$BASE/accounts/$UID_")
  grep -q "\"stringValue\": *\"$ID\"" "$RESP" && kept="$code" || kept="$code-otro-id"
  check "La asociación sigue apuntando al primer QSym ID" 200 "$kept"
  echo "Identidad de humo: $ID @$NAME (cuenta ${UID_:0:6}…)"
fi
echo "Resultado: $pass correctas, $fail fallidas · $(date -u +%Y-%m-%dT%H:%M:%SZ)"
[[ $fail -eq 0 ]]
