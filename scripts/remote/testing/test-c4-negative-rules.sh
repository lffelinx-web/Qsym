#!/usr/bin/env bash
# C4 · Batería negativa de seguridad de las reglas de mensajería candidatas (firebase/drafts/001-c)
# en Firebase Emulator Suite (demo-qsym), dentro de `firebase emulators:exec --config firebase.c0-draft.json`.
# Complementa test-c0-messaging-rules.sh (orden canónico, límites, ULID y cursores) con:
#   1. acceso a conversaciones ajenas (lecturas, consultas, consultas de grupo, batchGet, existencia);
#   2. suplantación del remitente y del creador;
#   3. identificadores y documentos malformados (tipos, campos de menos, rutas);
#   4. modificaciones y eliminaciones no autorizadas (PATCH con máscara, transformaciones, delete);
#   5. atomicidad de los lotes (nada parcial queda escrito);
#   6. denegación por defecto fuera de las rutas previstas, también en la identidad.
# Nunca contacta el proyecto remoto. Solo identidades ficticias del emulador.
set -euo pipefail
: "${FIRESTORE_EMULATOR_HOST:?Ejecutar dentro de firebase emulators:exec}"
[[ "$FIRESTORE_EMULATOR_HOST" =~ ^(127\.0\.0\.1|localhost):[0-9]+$ ]] || { echo "Emulador no local." >&2; exit 1; }
AUTH_HOST="${FIREBASE_AUTH_EMULATOR_HOST:-127.0.0.1:9099}"
[[ "$AUTH_HOST" =~ ^(127\.0\.0\.1|localhost):[0-9]+$ ]] || { echo "Emulador de Auth no local." >&2; exit 1; }
command -v jq >/dev/null || { echo "::error::Falta jq."; exit 1; }

DB="projects/demo-qsym/databases/(default)"
BASE="http://$FIRESTORE_EMULATOR_HOST/v1/$DB/documents"
SIGNUP="http://$AUTH_HOST/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0

check() { # descripción, códigos esperados (regex), obtenido
  if [[ "$3" =~ ^($2)$ ]]; then echo "✅ $1 → $3"; pass=$((pass+1))
  else
    echo "❌ $1 → $3 (esperado $2)"; fail=$((fail+1))
    local why; why=$(jq -r '.error.message? // (.[0].error.message?) // empty' "$WORK/body" 2>/dev/null | head -1 | cut -c1-240)
    [[ -n "$why" ]] && echo "   ↳ servidor: $why"
  fi
}
echo "bash $BASH_VERSION"
section() { echo; echo "── $1"; }
req() { # token método url [datos] → código HTTP; cuerpo en $WORK/body
  local tok=$1 method=$2 url=$3 data=${4:-}
  local args=(-sS -g -o "$WORK/body" -w '%{http_code}' -X "$method" -H 'Content-Type: application/json')
  [[ "$tok" != "-" ]] && args+=(-H "Authorization: Bearer $tok")
  [[ -n "$data" ]] && args+=(--data-binary "$data")
  curl "${args[@]}" "$url"
}
commit() { req "$1" POST "$BASE:commit" "{\"writes\":[$2]}"; }

# ── Preparación (escrituras administrativas DEL EMULADOR; IDs distintos de los de C0) ──────────
P=PPPPPPPPPPPPPPPP; Q=QQQQQQQQQQQQQQQQ; R=RRRRRRRRRRRRRRRR; S=SSSSSSSSSSSSSSSS
signup() { curl -sS -X POST -H 'Content-Type: application/json' -d '{"returnSecureToken":true}' "$SIGNUP" | jq -r '"\(.localId) \(.idToken)"'; }
admin_put() {
  local code; code=$(req owner PATCH "$BASE/$1" "{\"fields\":$2}")
  [[ "$code" == 200 ]] || { echo "❌ Preparación: no se pudo escribir $1 ($code)"; exit 1; }
}
make_identity() { # qsymId usuario → "uid token"
  local uid tok; read -r uid tok < <(signup)
  admin_put "accounts/$uid" "{\"qsymId\":{\"stringValue\":\"$1\"},\"createdAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}"
  admin_put "profiles/$1" "{\"qsymId\":{\"stringValue\":\"$1\"},\"username\":{\"stringValue\":\"$2\"},\"displayName\":{\"stringValue\":\"C4 $2\"},\"createdAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}"
  admin_put "usernames/$2" "{\"qsymId\":{\"stringValue\":\"$1\"}}"
  echo "$uid $tok"
}
read -r UP TP < <(make_identity "$P" c4_prueba_p)
read -r _ TQ < <(make_identity "$Q" c4_prueba_q)
read -r _ TR < <(make_identity "$R" c4_prueba_r)
read -r _ TN < <(signup)                 # sesión anónima SIN identidad
for t in "$TP" "$TQ" "$TR" "$TN"; do [[ "$t" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "❌ Preparación fallida"; exit 1; }; done

PQ="dm1_${P}_${Q}"
mj() { local out="" m; for m in "$@"; do out="$out${out:+,}{\"stringValue\":\"$m\"}"; done; echo "$out"; }
# Campos de una conversación (sin \" en las llamadas: bash 3.2 de macOS no los desescapa dentro de "$( … )").
conv_fields() { printf '{"members":{"arrayValue":{"values":[%s]}},"createdBy":{"stringValue":"%s"}}' "$(mj "$1" "$2")" "$3"; }
conv_write() { # cid camposJSON [transform yes|no] [precondición]
  local trans=""; [[ "${3:-yes}" == yes ]] && trans=',"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}]'
  printf '{"update":{"name":"%s/documents/conversations/%s","fields":%s}%s,"currentDocument":{"exists":%s}}' "$DB" "$1" "$2" "$trans" "${4:-false}"
}
msg_write() { # cid mid camposJSON [transform yes|no] [precondición]
  local trans=""; [[ "${4:-yes}" == yes ]] && trans=',"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}]'
  printf '{"update":{"name":"%s/documents/conversations/%s/messages/%s","fields":%s}%s,"currentDocument":{"exists":%s}}' "$DB" "$1" "$2" "$3" "$trans" "${5:-false}"
}
fields() { # sender cuerpoJSON [extra]
  printf '{"senderId":{"stringValue":"%s"},"body":{"stringValue":%s},"clientCreatedAt":{"timestampValue":"2026-12-09T00:00:00Z"}%s}' "$1" "$2" "${3:-}"
}
mid() { local z=$((26 - ${#1} - ${#2})); printf '%s%s%s' "$1" "$(printf "%${z}s" '' | tr ' ' 0)" "$2"; }
# Contador en archivo: `$(next)` se ejecuta en una subshell y una variable no avanzaría.
echo 0 >"$WORK/n"
next() { local c; c=$(( $(cat "$WORK/n") + 1 )); echo "$c" >"$WORK/n"; mid 01JK "$c"; }

code=$(commit "$TP" "$(conv_write "$PQ" "$(conv_fields "$P" "$Q" "$P")")")
check "Preparación: P crea P–Q" 200 "$code"
M0=$(next)
check "Preparación: P envía un mensaje a P–Q" 200 "$(commit "$TP" "$(msg_write "$PQ" "$M0" "$(fields "$P" '"hola Q"')")")"
echo "Preparadas 3 identidades ficticias (P, Q, R), 1 sesión sin identidad (N) y la conversación P–Q."

section "1. Conversaciones ajenas: ni lectura ni existencia"
check "R lee P–Q" 403 "$(req "$TR" GET "$BASE/conversations/$PQ")"
check "R lee un mensaje de P–Q" 403 "$(req "$TR" GET "$BASE/conversations/$PQ/messages/$M0")"
check "R lee un mensaje inexistente de P–Q (sin filtrar si existe)" 403 "$(req "$TR" GET "$BASE/conversations/$PQ/messages/$(mid 01JK 999)")"
check "R lee P–S, ajena e inexistente (sin filtrar)" 403 "$(req "$TR" GET "$BASE/conversations/dm1_${P}_${S}")"
q_msgs() { req "$1" POST "$BASE/conversations/$2:runQuery" "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"messages\"}]${3:-}}}"; }
check "R consulta los mensajes de P–Q" 403 "$(q_msgs "$TR" "$PQ")"
check "R consulta los mensajes de P–Q con límite 1" 403 "$(q_msgs "$TR" "$PQ" ',"limit":1')"
code=$(q_msgs "$TR" "$PQ" ",\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"senderId\"},\"op\":\"EQUAL\",\"value\":{\"stringValue\":\"$P\"}}}")
check "R consulta los mensajes de P–Q filtrando por remitente" 403 "$code"
group() { req "$1" POST "$BASE:runQuery" '{"structuredQuery":{"from":[{"collectionId":"messages","allDescendants":true}]}}'; }
check "R: consulta de grupo de colecciones sobre messages" 403 "$(group "$TR")"
check "P: consulta de grupo sobre messages (también la propia se deniega)" 403 "$(group "$TP")"
code=$(req "$TR" POST "$BASE:runQuery" "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"conversations\"}],\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"members\"},\"op\":\"ARRAY_CONTAINS\",\"value\":{\"stringValue\":\"$P\"}}}}}")
check "R: lista de conversaciones de P (array-contains P)" 403 "$code"
code=$(req "$TR" POST "$BASE:runQuery" "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"conversations\"}],\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"members\"},\"op\":\"ARRAY_CONTAINS_ANY\",\"value\":{\"arrayValue\":{\"values\":[$(mj "$P" "$R")]}}}}}}")
check "R: lista de conversaciones con IN [P, R]" 403 "$code"
code=$(req "$TR" POST "$BASE:batchGet" "{\"documents\":[\"$DB/documents/conversations/$PQ\"]}")
[[ "$code" == 200 ]] && grep -q '"found"' "$WORK/body" && code="200-con-datos"
check "R: batchGet de P–Q (nunca devuelve el documento)" "403|200" "$code"
check "Sin sesión: mensajes de P–Q" 403 "$(q_msgs - "$PQ")"
check "N (sin identidad): mensajes de P–Q" 403 "$(q_msgs "$TN" "$PQ")"
check "P lee un mensaje de una conversación propia inexistente (P–R)" 403 "$(req "$TP" GET "$BASE/conversations/dm1_${P}_${R}/messages/$M0")"

section "2. Suplantación del remitente y del creador"
check "Q escribe en P–Q como P" 403 "$(commit "$TQ" "$(msg_write "$PQ" "$(next)" "$(fields "$P" '"soy P"')")")"
check "R escribe en P–Q como P" 403 "$(commit "$TR" "$(msg_write "$PQ" "$(next)" "$(fields "$P" '"soy P"')")")"
check "R escribe en P–Q como sí mismo" 403 "$(commit "$TR" "$(msg_write "$PQ" "$(next)" "$(fields "$R" '"intruso"')")")"
check "N (sin identidad) escribe en P–Q como P" 403 "$(commit "$TN" "$(msg_write "$PQ" "$(next)" "$(fields "$P" '"x"')")")"
check "Sin sesión escribe en P–Q como P" 403 "$(commit - "$(msg_write "$PQ" "$(next)" "$(fields "$P" '"x"')")")"
check "P escribe con su UID de Firebase como remitente" 403 "$(commit "$TP" "$(msg_write "$PQ" "$(next)" "$(fields "$UP" '"x"')")")"
check "P escribe con su QSym ID en minúsculas" 403 "$(commit "$TP" "$(msg_write "$PQ" "$(next)" "$(fields "$(tr 'A-Z' 'a-z' <<<"$P")" '"x"')")")"
code=$(commit "$TP" "$(conv_write "dm1_${P}_${R}" "$(conv_fields "$P" "$R" "$R")")")
check "P crea P–R con createdBy R" 403 "$code"
code=$(commit "$TR" "$(conv_write "dm1_${Q}_${S}" "$(conv_fields "$Q" "$S" "$Q")")")
check "R crea Q–S en nombre de otros (createdBy Q)" 403 "$code"

section "3. Identificadores y documentos malformados"
for bad in "01jk000000000000000000000x" "01JK0000000000000000000I01" "01JK0000000000000000000L01" "01JK0000000000000000000O01" "01JK0000000000000000000U01" "01JK-00000000000000000000A" "01JK0000000000000000000É01"; do
  # Rechazo por las reglas (403) o, con caracteres fuera del alfabeto de rutas, por la API (400).
  check "ID de mensaje no válido ($bad)" "400|403" "$(commit "$TP" "$(msg_write "$PQ" "$bad" "$(fields "$P" '"x"')")")"
done
mal() { commit "$TP" "$(msg_write "$PQ" "$(next)" "$1" "${2:-yes}")"; }
code=$(mal "{\"senderId\":{\"stringValue\":\"$P\"},\"body\":{\"arrayValue\":{\"values\":[{\"stringValue\":\"x\"}]}},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}")
check "body como lista" 403 "$code"
code=$(mal "{\"senderId\":{\"stringValue\":\"$P\"},\"body\":{\"mapValue\":{\"fields\":{\"t\":{\"stringValue\":\"x\"}}}},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}")
check "body como mapa" 403 "$code"
code=$(mal "{\"senderId\":{\"stringValue\":\"$P\"},\"body\":{\"nullValue\":null},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}")
check "body nulo" 403 "$code"
code=$(mal "{\"senderId\":{\"stringValue\":\"$P\"},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}")
check "Sin body" 403 "$code"
code=$(mal "{\"body\":{\"stringValue\":\"x\"},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}")
check "Sin senderId" 403 "$code"
code=$(mal "{\"senderId\":{\"integerValue\":\"1\"},\"body\":{\"stringValue\":\"x\"},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-09T00:00:00Z\"}}")
check "senderId numérico" 403 "$code"
code=$(mal "{\"senderId\":{\"stringValue\":\"$P\"},\"body\":{\"stringValue\":\"x\"},\"clientCreatedAt\":{\"nullValue\":null}}")
check "clientCreatedAt nulo" 403 "$code"
check "Campo anidado de más (metadata)" 403 "$(mal "$(fields "$P" '"x"' ',"metadata":{"mapValue":{"fields":{"leido":{"booleanValue":true}}}}')")"
check "createdAt del cliente como texto" 403 "$(mal "$(fields "$P" '"x"' ',"createdAt":{"stringValue":"ahora"}')" no)"
check "Mensaje en un cid malformado (dm1_P)" 403 "$(commit "$TP" "$(msg_write "dm1_${P}" "$(next)" "$(fields "$P" '"x"')")")"
check "Mensaje en un cid con sufijo (dm1_P_Q_x)" 403 "$(commit "$TP" "$(msg_write "${PQ}_x" "$(next)" "$(fields "$P" '"x"')")")"
check "Mensaje en un cid en minúsculas" 403 "$(commit "$TP" "$(msg_write "$(tr 'A-Z' 'a-z' <<<"$PQ")" "$(next)" "$(fields "$P" '"x"')")")"
cw() { commit "$TP" "$(conv_write "dm1_${P}_${R}" "$1")"; }
check "Conversación con members numéricos" 403 "$(cw '{"members":{"arrayValue":{"values":[{"integerValue":"1"},{"integerValue":"2"}]}},"createdBy":{"stringValue":"'"$P"'"}}')"
code=$(cw "{\"members\":{\"mapValue\":{\"fields\":{\"a\":{\"stringValue\":\"$P\"},\"b\":{\"stringValue\":\"$R\"}}}},\"createdBy\":{\"stringValue\":\"$P\"}}")
check "Conversación con members como mapa" 403 "$code"
code=$(cw "{\"members\":{\"arrayValue\":{\"values\":[$(mj "$P" "$R")]}}}")
check "Conversación sin createdBy" 403 "$code"
code=$(cw "{\"members\":{\"arrayValue\":{\"values\":[$(mj "$P" "$R")]}},\"createdBy\":{\"integerValue\":\"1\"}}")
check "Conversación con createdBy numérico" 403 "$code"
code=$(cw "{\"createdBy\":{\"stringValue\":\"$P\"}}")
check "Conversación sin members" 403 "$code"
code=$(commit "$TP" "$(conv_write "dm1_${P:1}_${R}" "$(conv_fields "${P:1}" "$R" "$P")")")
check "Conversación con QSym ID de 15 caracteres" 403 "$code"

section "4. Modificaciones y eliminaciones no autorizadas"
mask() { # token ruta camposJSON campo… → PATCH con updateMask
  local tok=$1 path=$2 data=$3; shift 3; local q="" f
  for f in "$@"; do q="$q${q:+&}updateMask.fieldPaths=$f"; done
  req "$tok" PATCH "$BASE/$path?$q" "{\"fields\":$data}"
}
check "P edita el texto de su mensaje (updateMask body)" 403 "$(mask "$TP" "conversations/$PQ/messages/$M0" '{"body":{"stringValue":"editado"}}' body)"
code=$(mask "$TQ" "conversations/$PQ/messages/$M0" "{\"senderId\":{\"stringValue\":\"$Q\"}}" senderId)
check "Q cambia el remitente de un mensaje de P" 403 "$code"
check "P añade un campo a su mensaje" 403 "$(mask "$TP" "conversations/$PQ/messages/$M0" '{"leido":{"booleanValue":true}}' leido)"
code=$(commit "$TP" "{\"transform\":{\"document\":\"$DB/documents/conversations/$PQ/messages/$M0\",\"fieldTransforms\":[{\"fieldPath\":\"createdAt\",\"setToServerValue\":\"REQUEST_TIME\"}]}}")
check "P reescribe createdAt con una transformación" 403 "$code"
check "P sobrescribe su mensaje (precondición exists:true)" 403 "$(commit "$TP" "$(msg_write "$PQ" "$M0" "$(fields "$P" '"otro"')" yes true)")"
check "P borra su mensaje" 403 "$(req "$TP" DELETE "$BASE/conversations/$PQ/messages/$M0")"
check "Q borra un mensaje de P" 403 "$(req "$TQ" DELETE "$BASE/conversations/$PQ/messages/$M0")"
check "R borra un mensaje de P–Q" 403 "$(req "$TR" DELETE "$BASE/conversations/$PQ/messages/$M0")"
code=$(commit "$TP" "{\"delete\":\"$DB/documents/conversations/$PQ/messages/$M0\"}")
check "Borrado de mensaje dentro de un commit" 403 "$code"
code=$(mask "$TP" "conversations/$PQ" "{\"members\":{\"arrayValue\":{\"values\":[$(mj "$P" "$Q" "$R")]}}}" members)
check "P añade a R a P–Q (updateMask members)" 403 "$code"
code=$(mask "$TQ" "conversations/$PQ" "{\"createdBy\":{\"stringValue\":\"$Q\"}}" createdBy)
check "Q cambia createdBy de P–Q" 403 "$code"
code=$(commit "$TR" "{\"transform\":{\"document\":\"$DB/documents/conversations/$PQ\",\"fieldTransforms\":[{\"fieldPath\":\"members\",\"appendMissingElements\":{\"values\":[$(mj "$R")]}}]}}")
check "R se añade a P–Q con arrayUnion" 403 "$code"
check "Q borra P–Q" 403 "$(req "$TQ" DELETE "$BASE/conversations/$PQ")"
code=$(commit "$TP" "{\"delete\":\"$DB/documents/conversations/$PQ\"}")
check "Borrado de P–Q dentro de un commit" 403 "$code"
check "P–Q sigue intacta (miembros y creador)" "200 $P $Q $P" "$(req "$TP" GET "$BASE/conversations/$PQ") $(jq -r '[.fields.members.arrayValue.values[].stringValue, .fields.createdBy.stringValue] | join(" ")' "$WORK/body")"
check "El mensaje sigue intacto (texto y remitente)" "200 hola Q $P" "$(req "$TQ" GET "$BASE/conversations/$PQ/messages/$M0") $(jq -r '[.fields.body.stringValue, .fields.senderId.stringValue] | join(" ")' "$WORK/body")"

section "5. Lotes atómicos: nada parcial queda escrito"
PR="dm1_${P}_${R}"; MB=$(next)
code=$(commit "$TP" "$(conv_write "$PR" "$(conv_fields "$P" "$R" "$P")"),$(msg_write "$PR" "$MB" "$(fields "$P" '"x"')")")
check "Crear P–R y su primer mensaje en el mismo commit" 403 "$code"
check "P–R no quedó creada" 404 "$(req "$TP" GET "$BASE/conversations/$PR")"
MV=$(next); MX=$(next)
check "Lote con un mensaje válido y otro suplantado" 403 "$(commit "$TP" "$(msg_write "$PQ" "$MV" "$(fields "$P" '"válido"')"),$(msg_write "$PQ" "$MX" "$(fields "$Q" '"suplantado"')")")"
check "El mensaje válido del lote rechazado no existe" 404 "$(req "$TP" GET "$BASE/conversations/$PQ/messages/$MV")"
EDIT=$(printf '{"update":{"name":"%s/documents/conversations/%s/messages/%s","fields":{"body":{"stringValue":"editado"}}},"updateMask":{"fieldPaths":["body"]}}' "$DB" "$PQ" "$M0")
code=$(commit "$TP" "$(msg_write "$PQ" "$MV" "$(fields "$P" '"válido"')"),$EDIT")
check "Lote: mensaje válido + edición de otro" 403 "$code"
check "Sigue sin existir" 404 "$(req "$TP" GET "$BASE/conversations/$PQ/messages/$MV")"

section "6. Denegación por defecto fuera de las rutas previstas"
check "Colección raíz messages" 403 "$(req "$TP" PATCH "$BASE/messages/$(next)" "$(fields "$P" '"x"' | sed 's/^/{"fields":/; s/$/}/')")"
check "Subcolección desconocida de una conversación" 403 "$(req "$TP" PATCH "$BASE/conversations/$PQ/typing/$P" '{"fields":{"on":{"booleanValue":true}}}')"
check "Subcolección bajo un mensaje (respuestas)" 403 "$(req "$TP" PATCH "$BASE/conversations/$PQ/messages/$M0/replies/r1" '{"fields":{"x":{"stringValue":"y"}}}')"
check "Lectura de una subcolección bajo un mensaje" 403 "$(req "$TP" POST "$BASE/conversations/$PQ/messages/$M0:runQuery" '{"structuredQuery":{"from":[{"collectionId":"replies"}]}}')"
check "P modifica el perfil de Q" 403 "$(mask "$TP" "profiles/$Q" '{"displayName":{"stringValue":"hackeado"}}' displayName)"
check "P borra su propia reserva de usuario" 403 "$(req "$TP" DELETE "$BASE/usernames/c4_prueba_p")"
check "P lee la asociación privada de otro" 403 "$(req "$TP" GET "$BASE/accounts/otro-uid")"
check "P lista los perfiles" 403 "$(req "$TP" POST "$BASE:runQuery" '{"structuredQuery":{"from":[{"collectionId":"profiles"}]}}')"

echo
echo "Resultado: $pass correctas, $fail fallidas"
[[ $fail -eq 0 ]]
