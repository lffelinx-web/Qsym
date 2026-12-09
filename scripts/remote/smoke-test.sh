#!/usr/bin/env bash
# Pruebas de humo de las reglas de Firestore en lfaz-qsym-dev (docs/DEPLOYMENT-RULES-PLAN.md).
# Solo se ejecutan contra el proyecto remoto con la confirmación explícita de LF’AZ.
#
# Uso:
#   smoke-test.sh --self-test
#       Herramientas, temporales y listas de destinos. Sin red.
#   smoke-test.sh --remote <GoogleService-Info.plist> --expect identity|messaging|deny-all
#       ÚNICO modo que contacta Google, y solo lfaz-qsym-dev. Exige --remote.
#   smoke-test.sh --emulator --expect identity|messaging|deny-all
#       Firebase Emulator Suite en 127.0.0.1, localhost o ::1 (CI). Sin credenciales.
#   smoke-test.sh --mock <transporte simulado> --expect identity|deny-all
#       Transporte simulado y destinos .invalid. Si falta el transporte, se detiene.
#
# Protecciones:
# - Sin --remote no existe ninguna ruta hacia googleapis.com.
# - Cada petición se valida contra la lista de destinos del modo antes de enviarse.
# - --mock exige un ejecutable marcado como QSYM-MOCK-TRANSPORT. Nunca usa el curl del sistema.
# - --emulator solo acepta un host de bucle local.
# - Clave y token solo en temporales privados (mktemp -d, umask 077), borrados siempre al salir.
# - Crea UNA cuenta anónima y, con «identity», UNA identidad «smoke_<aleatorio>». Con «messaging»,
#   DOS cuentas e identidades de humo, UNA conversación entre ellas y UN mensaje ficticio. No borra nada.
# - «identity» comprueba además que la mensajería NO está habilitada (reglas de identidad solas).
# Funciona en macOS, Linux y Windows (Git Bash).
set -euo pipefail
umask 077

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
refuse() { echo "⛔ $1" >&2; exit "${2:-2}"; }

# --- Archivos temporales privados con limpieza garantizada -------------------------------
WORK=$(mktemp -d "${TMPDIR:-/tmp}/qsym-smoke.XXXXXXXXXX")
cleanup() { local rc=$?; rm -rf -- "$WORK"; exit "$rc"; }   # conserva el código (bash 3.2)
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
chmod 700 "$WORK" 2>/dev/null || true
RESP="$WORK/response"      # cuerpo de la última respuesta (puede contener tokens)
KEY_H="$WORK/key.header"   # cabecera con la clave de API
AUTH_H="$WORK/auth.header" # cabecera con el token de la sesión anónima
: >"$RESP"

pass=0; fail=0
# http() se ejecuta en una subshell ($(…)): si una protección salta, deja el motivo en
# $WORK/stop y check() detiene el script principal antes de cualquier otra petición.
stop_from_subshell() { printf '%s\n%s\n' "$2" "$1" >"$WORK/stop"; exit "$2"; }
check() { # descripción, códigos esperados (regex), código obtenido
  if [[ -f "$WORK/stop" ]]; then
    local code reason; { read -r code; read -r reason; } <"$WORK/stop"
    refuse "$reason Ejecución detenida; no se envía nada más." "$code"
  fi
  if [[ "$3" =~ ^($2)$ ]]; then echo "✅ $1 → $3"; pass=$((pass+1)); else
    echo "❌ $1 → $3 (esperado $2)"; fail=$((fail+1))
    # Motivo del servidor (las respuestas de error nunca contienen tokens).
    local why; why=$(sed -nE 's/.*"message": *"([^"]{0,240}).*/\1/p' "$RESP" 2>/dev/null | head -1)
    [[ -n "$why" ]] && echo "   ↳ servidor: $why"
  fi
}

# --- Transporte y lista de destinos ------------------------------------------------------
TRANSPORT=""        # ejecutable que hace las peticiones; se fija según el modo
ALLOWED=()          # prefijos de URL permitidos en este modo
url_allowed() { # url → 0 si empieza por algún prefijo permitido
  local prefix
  for prefix in ${ALLOWED[@]+"${ALLOWED[@]}"}; do [[ "$1" == "$prefix"* ]] && return 0; done
  return 1
}
http() {
  local arg urls=0 dest=""
  [[ -f "$WORK/stop" ]] && exit 4
  [[ -n "$TRANSPORT" ]] || stop_from_subshell "Transporte no fijado." 4
  for arg in "$@"; do
    if [[ "$arg" =~ ^[A-Za-z][A-Za-z0-9+.-]*:// ]]; then
      urls=$((urls+1)); dest="$arg"
      url_allowed "$arg" || stop_from_subshell "Destino no permitido en el modo ${mode_flag#--}: ${arg%%\?*}." 4
    fi
  done
  [[ $urls -eq 1 ]] || stop_from_subshell "Cada petición debe tener exactamente un destino." 4
  local out
  out=$("$TRANSPORT" -sS -m 20 -o "$RESP" -w '%{http_code}' "$@" 2>/dev/null) || true
  if [[ ! "$out" =~ ^[0-9]{3}$ || "$out" == "000" ]]; then
    # Un ensayo simulado sin transporte funcional se detiene: nunca se «rellena» un resultado.
    [[ "$mode_flag" == "--mock" ]] && stop_from_subshell "El transporte simulado no respondió." 3
    # Sin respuesta (red, DNS, proxy…): se detiene en la primera, sin insistir.
    stop_from_subshell "Sin respuesta de ${dest%%/v1*}." 5
  fi
  echo "$out"
}
# Lectura ACOTADA de /dev/urandom: con SIGPIPE ignorado (p. ej. GitHub Actions), «tr < /dev/urandom | head»
# no termina nunca en macOS. 4 KiB dan cientos de caracteres válidos.
rand_chars() { { head -c 4096 /dev/urandom | LC_ALL=C tr -dc "$1" 2>/dev/null | head -c "$2"; } || true; }

REMOTE_PREFIXES=("https://firestore.googleapis.com/v1/projects/lfaz-qsym-dev/databases/(default)/documents"
                 "https://identitytoolkit.googleapis.com/v1/accounts:signUp")
MOCK_ORIGIN="http://qsym-smoke.invalid"   # .invalid: TLD reservado (RFC 2606), nunca resuelve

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
  # Listas de destinos (sin red).
  ALLOWED=("$MOCK_ORIGIN/")
  url_allowed "https://firestore.googleapis.com/v1/x" && check "Modo simulado rechaza googleapis.com" 0 1 || check "Modo simulado rechaza googleapis.com" 0 0
  url_allowed "$MOCK_ORIGIN/v1/x" && check "Modo simulado acepta $MOCK_ORIGIN" 0 0 || check "Modo simulado acepta $MOCK_ORIGIN" 0 1
  ALLOWED=("${REMOTE_PREFIXES[@]}")
  url_allowed "https://firestore.googleapis.com/v1/projects/otro-proyecto/databases/(default)/documents/x" \
    && check "Modo remoto rechaza otros proyectos" 0 1 || check "Modo remoto rechaza otros proyectos" 0 0
  echo "Directorio temporal (se borrará al salir): $WORK"
  echo "Resultado: $pass correctas, $fail fallidas"
  [[ $fail -eq 0 ]]; exit
fi

mode_flag="${1:-}"
case "$mode_flag" in
  --remote)   target="${2:-}"; shift 2 2>/dev/null || usage ;;
  --mock)     target="${2:-}"; shift 2 2>/dev/null || usage ;;
  --emulator) target="";       shift ;;
  "")         usage ;;
  *)          refuse "Falta el modo. Para contactar lfaz-qsym-dev hay que indicar --remote de forma explícita (ver --help)." ;;
esac
[[ "${1:-}" == "--expect" && "${2:-}" =~ ^(identity|messaging|deny-all)$ && $# -eq 2 ]] || usage
expect="$2"

case "$mode_flag" in
  --remote)
    plist="$target"; [[ -n "$plist" && -f "$plist" ]] || refuse "No se encuentra el plist: $plist"
    val() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$plist" | tr -d '\r'; }
    PROJECT=$(val PROJECT_ID); BUNDLE=$(val BUNDLE_ID)
    [[ "$PROJECT" == "lfaz-qsym-dev" ]] || refuse "Proyecto inesperado en el plist: «${PROJECT}». Solo se admite lfaz-qsym-dev."
    [[ "$BUNDLE" == "com.lfaz.qsym" ]] || refuse "Bundle inesperado en el plist: «${BUNDLE}»."
    [[ -z "${QSYM_SMOKE_MOCK:-}" ]] || refuse "QSYM_SMOKE_MOCK está definido: no se mezcla un ensayo simulado con el modo remoto."
    TRANSPORT=$(command -v curl) || refuse "No hay curl."
    printf 'X-Goog-Api-Key: %s\n' "$(val API_KEY)" >"$KEY_H"
    FIRESTORE_URL="https://firestore.googleapis.com/v1"
    SIGNUP_URL="https://identitytoolkit.googleapis.com/v1/accounts:signUp"
    ALLOWED=("${REMOTE_PREFIXES[@]}")
    ;;
  --emulator)
    host="${QSYM_EMULATOR_HOST:-127.0.0.1}"
    [[ "$host" =~ ^(127\.0\.0\.1|localhost|::1|\[::1\])$ ]] || refuse "El emulador debe estar en el bucle local (recibido «${host}»)."
    [[ "$host" == "::1" ]] && host="[::1]"
    PROJECT="demo-qsym"; BUNDLE="com.lfaz.qsym"
    TRANSPORT=$(command -v curl) || refuse "No hay curl."
    printf 'X-Goog-Api-Key: demo\n' >"$KEY_H"
    FIRESTORE_URL="http://$host:8080/v1"
    SIGNUP_URL="http://$host:9099/identitytoolkit.googleapis.com/v1/accounts:signUp"
    ALLOWED=("http://$host:8080/v1/projects/demo-qsym/" "http://$host:9099/identitytoolkit.googleapis.com/")
    ;;
  --mock)
    # El transporte simulado es obligatorio y se usa por su ruta: nunca el curl del PATH.
    [[ -n "$target" && -f "$target" && -x "$target" ]] || refuse "Transporte simulado no disponible: «${target}». No se envía nada." 3
    grep -q "QSYM-MOCK-TRANSPORT" "$target" || refuse "«${target}» no es un transporte simulado de QSym. No se envía nada." 3
    PROJECT="demo-qsym"; BUNDLE="com.lfaz.qsym"
    TRANSPORT="$target"
    printf 'X-Goog-Api-Key: demo-mock\n' >"$KEY_H"
    FIRESTORE_URL="$MOCK_ORIGIN/v1"
    SIGNUP_URL="$MOCK_ORIGIN/identitytoolkit.googleapis.com/v1/accounts:signUp"
    ALLOWED=("$MOCK_ORIGIN/")
    ;;
esac
echo "Modo: ${mode_flag#--} · destino: $PROJECT · esperado: $expect"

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

  # Conversación propia inexistente con un QSym ID cualquiera (orden canónico por bytes).
  OTHER=$(rand_id)
  first() { printf '%s\n%s\n' "$1" "$2" | LC_ALL=C sort | head -1; }
  pair() { local lo; lo=$(first "$1" "$2"); [[ "$lo" == "$1" ]] && echo "dm1_$1_$2" || echo "dm1_$2_$1"; }
  OWN_CID=$(pair "$ID" "$OTHER")

  if [[ "$expect" == "identity" ]]; then
    # 6. Reglas de identidad solas: la mensajería NO está habilitada (reversión de 001-C).
    check "Mensajería no habilitada: lectura de conversación propia inexistente" 403 "$(http -H @"$AUTH_H" "$BASE/conversations/$OWN_CID")"
    # Una consulta que ninguna regla permite se rechaza con 403 (o 400 en el emulador); nunca devuelve documentos.
    code=$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' \
      -d "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"conversations\"}],\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"members\"},\"op\":\"ARRAY_CONTAINS\",\"value\":{\"stringValue\":\"$ID\"}}}}}" "$BASE:runQuery")
    grep -q '"document"' "$RESP" && code="$code-con-datos"
    [[ "$code" == 400 ]] && code="400 ($(sed -nE 's/.*"status": *"([A-Z_]+)".*/\1/p' "$RESP" | head -1))"
    check "Mensajería no habilitada: listado de conversaciones propias" "403|400 \([A-Z_]*\)" "$code"
    if [[ -n "${QSYM_SMOKE_KNOWN_CONVERSATION:-}" ]]; then
      check "Mensajería no habilitada: conversación creada antes de la reversión" 403 \
        "$(http -H @"$AUTH_H" "$BASE/conversations/$QSYM_SMOKE_KNOWN_CONVERSATION")"
    fi
  else
    # 6. Mensajería (SPEC-001-C §4 y §5): segunda identidad de humo, conversación y un mensaje ficticio.
    #    Las consultas de lista y de mensajes ejercen los índices de §7 (P6: sin FAILED_PRECONDITION).
    AUTH2_H="$WORK/auth2.header"
    code=$(http -X POST "$SIGNUP_URL" -H @"$KEY_H" \
      -H "X-Ios-Bundle-Identifier: $BUNDLE" -H 'Content-Type: application/json' -d '{"returnSecureToken":true}')
    check "Segunda alta anónima (identidad B de humo)" 200 "$code"
    UID2=$(sed -nE 's/.*"localId": *"([^"]+)".*/\1/p' "$RESP")
    printf 'Authorization: Bearer %s\n' "$(sed -nE 's/.*"idToken": *"([^"]+)".*/\1/p' "$RESP")" >"$AUTH2_H"
    : >"$RESP"
    [[ -n "$UID2" ]] || { echo "❌ No se obtuvo la segunda sesión anónima; se detiene."; exit 1; }
    IDB=$(rand_id); NAMEB=$(rand_name)
    check "Registro atómico de la identidad B de humo" 200 "$(http -H @"$AUTH2_H" -X POST -H 'Content-Type: application/json' \
      -d "$(registration "$UID2" "$IDB" "$NAMEB" precondition)" "$COMMIT")"
    CID=$(pair "$ID" "$IDB"); M0=$(first "$ID" "$IDB"); M1=$([[ "$M0" == "$ID" ]] && echo "$IDB" || echo "$ID")
    check "A lee su conversación con B antes de crearla → «no existe»" 404 "$(http -H @"$AUTH_H" "$BASE/conversations/$CID")"
    code=$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' -d \
      "{\"writes\":[{\"update\":{\"name\":\"$DB/documents/conversations/$CID\",\"fields\":{\"members\":{\"arrayValue\":{\"values\":[{\"stringValue\":\"$M0\"},{\"stringValue\":\"$M1\"}]}},\"createdBy\":{\"stringValue\":\"$ID\"}}},\"updateTransforms\":[{\"fieldPath\":\"createdAt\",\"setToServerValue\":\"REQUEST_TIME\"}],\"currentDocument\":{\"exists\":false}}]}" "$COMMIT")
    check "A abre la conversación con B (orden canónico, hora del servidor)" 200 "$code"
    check "B lee la conversación" 200 "$(http -H @"$AUTH2_H" "$BASE/conversations/$CID")"
    code=$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' -d \
      "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"conversations\"}],\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"members\"},\"op\":\"ARRAY_CONTAINS\",\"value\":{\"stringValue\":\"$ID\"}}},\"orderBy\":[{\"field\":{\"fieldPath\":\"createdAt\"},\"direction\":\"DESCENDING\"}]}}" "$BASE:runQuery")
    grep -q 'FAILED_PRECONDITION' "$RESP" && code="$code-sin-indice"
    check "Lista de A (array-contains + createdAt desc: índice compuesto)" 200 "$code"
    check "La lista de A contiene la conversación" 1 "$(grep -c "conversations/$CID\"" "$RESP" || true)"
    MID="$(rand_chars '0-7' 1)$(rand_chars '0-9A-HJKMNP-TV-Z' 25)"
    msg_commit() { # cabecera remitente
      printf '{"writes":[{"update":{"name":"%s/documents/conversations/%s/messages/%s","fields":{"senderId":{"stringValue":"%s"},"body":{"stringValue":"Mensaje de humo ficticio"},"clientCreatedAt":{"timestampValue":"%s"}}},"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}],"currentDocument":{"exists":false}}]}' \
        "$DB" "$CID" "$1" "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    }
    check "A envía un mensaje ficticio (ULID, transacción con precondición)" 200 "$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' -d "$(msg_commit "$MID" "$ID")" "$COMMIT")"
    code=$(http -H @"$AUTH2_H" "$BASE/conversations/$CID/messages/$MID")
    grep -q '"stringValue": *"Mensaje de humo ficticio"' "$RESP" || code="$code-texto-distinto"
    check "B lee el mensaje con el texto exacto" 200 "$code"
    for dir in ASCENDING DESCENDING; do
      [[ "$dir" == ASCENDING ]] && label="ascendente: puesta al día" || label="descendente: historial";
      code=$(http -H @"$AUTH2_H" -X POST -H 'Content-Type: application/json' -d \
        "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"messages\"}],\"orderBy\":[{\"field\":{\"fieldPath\":\"createdAt\"},\"direction\":\"$dir\"},{\"field\":{\"fieldPath\":\"__name__\"},\"direction\":\"$dir\"}],\"limit\":50}}" \
        "$BASE/conversations/$CID:runQuery")
      grep -q 'FAILED_PRECONDITION' "$RESP" && code="$code-sin-indice"
      check "B consulta los mensajes (createdAt, __name__ $label)" 200 "$code"
    done
    check "La consulta devuelve 1 mensaje" 1 "$(grep -c "messages/$MID\"" "$RESP" || true)"
    # Negativas mínimas (la batería completa es C4, en el emulador).
    check "B escribe como A (suplantación)" 403 "$(http -H @"$AUTH2_H" -X POST -H 'Content-Type: application/json' \
      -d "$(msg_commit "$(rand_chars '0-7' 1)$(rand_chars '0-9A-HJKMNP-TV-Z' 25)" "$ID")" "$COMMIT")"
    check "A edita su mensaje" 403 "$(http -H @"$AUTH_H" -X PATCH -H 'Content-Type: application/json' \
      -d '{"fields":{"body":{"stringValue":"editado"}}}' "$BASE/conversations/$CID/messages/$MID?updateMask.fieldPaths=body")"
    check "A borra su mensaje" 403 "$(http -H @"$AUTH_H" -X DELETE "$BASE/conversations/$CID/messages/$MID")"
    check "B borra la conversación" 403 "$(http -H @"$AUTH2_H" -X DELETE "$BASE/conversations/$CID")"
    check "Sin sesión: lectura del mensaje" 403 "$(http "$BASE/conversations/$CID/messages/$MID")"
    check "A lee una conversación ajena inexistente (sin filtrar)" 403 "$(http -H @"$AUTH_H" "$BASE/conversations/$(pair "$IDB" "$OTHER")")"
    check "A consulta los mensajes de todas las conversaciones (grupo)" 403 "$(http -H @"$AUTH_H" -X POST -H 'Content-Type: application/json' \
      -d '{"structuredQuery":{"from":[{"collectionId":"messages","allDescendants":true}]}}' "$BASE:runQuery")"
    echo "Mensajería de humo: identidad B $IDB @$NAMEB (cuenta ${UID2:0:6}…) · conversación $CID · 1 mensaje ficticio"
  fi
fi
echo "Resultado: $pass correctas, $fail fallidas · $(date -u +%Y-%m-%dT%H:%M:%SZ)"
[[ $fail -eq 0 ]]
