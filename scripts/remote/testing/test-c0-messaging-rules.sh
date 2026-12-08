#!/usr/bin/env bash
# C0 · Ensayo de las reglas de mensajería en BORRADOR (firebase/drafts/001-c) en Firebase Emulator
# Suite (demo-qsym), dentro de `firebase emulators:exec --config firebase.c0-draft.json`.
# Nunca contacta el proyecto remoto. Solo identidades ficticias del emulador.
#
# Cubre SPEC-001-C rev. 3: §4.2 (orden canónico), §4.3 (lectura, creación y concurrencia),
# §5.2 (mensajes), §5.3 (límites y bytes exactos), §6.3 (cursores) y §15 P1 (ULID de 128 bits).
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
  else echo "❌ $1 → $3 (esperado $2)"; fail=$((fail+1)); fi
}
section() { echo; echo "── $1"; }

# req token método url [datos] → imprime el código HTTP; el cuerpo queda en $WORK/body.
req() {
  local tok=$1 method=$2 url=$3 data=${4:-}
  local args=(-sS -g -o "$WORK/body" -w '%{http_code}' -X "$method" -H 'Content-Type: application/json')
  [[ "$tok" != "-" ]] && args+=(-H "Authorization: Bearer $tok")
  [[ -n "$data" ]] && args+=(--data-binary "$data")
  curl "${args[@]}" "$url"
}

# ── Preparación: identidades ficticias (escrituras administrativas DEL EMULADOR) ──────────────
A=AAAAAAAAAAAAAAAA; B=BBBBBBBBBBBBBBBB; C=CCCCCCCCCCCCCCCC
D=0000000000000009                       # dígito < letra: comprueba el orden por bytes ASCII
Z=ZZZZZZZZZZZZZZZZ                       # QSym ID válido sin perfil
E=EEEEEEEEEEEEEEEE                       # QSym ID válido sin perfil, para conversaciones inexistentes

signup() { # → "uid token"
  curl -sS -X POST -H 'Content-Type: application/json' -d '{"returnSecureToken":true}' "$SIGNUP" \
    | jq -r '"\(.localId) \(.idToken)"'
}
admin_put() { # ruta, campos JSON
  local code; code=$(req owner PATCH "$BASE/$1" "{\"fields\":$2}")
  [[ "$code" == 200 ]] || { echo "❌ Preparación: no se pudo escribir $1 ($code)"; exit 1; }
}
make_identity() { # qsymId usuario nombre → imprime el token
  local uid tok; read -r uid tok < <(signup)
  admin_put "accounts/$uid" "{\"qsymId\":{\"stringValue\":\"$1\"},\"createdAt\":{\"timestampValue\":\"2026-12-08T00:00:00Z\"}}"
  admin_put "profiles/$1" "{\"qsymId\":{\"stringValue\":\"$1\"},\"username\":{\"stringValue\":\"$2\"},\"displayName\":{\"stringValue\":\"$3\"},\"createdAt\":{\"timestampValue\":\"2026-12-08T00:00:00Z\"}}"
  admin_put "usernames/$2" "{\"qsymId\":{\"stringValue\":\"$1\"}}"
  echo "$tok"
}
TA=$(make_identity "$A" c0_prueba_a "C0 Prueba A")
TB=$(make_identity "$B" c0_prueba_b "C0 Prueba B")
TC=$(make_identity "$C" c0_prueba_c "C0 Prueba C")
TD=$(make_identity "$D" c0_prueba_d "C0 Prueba D")
read -r _ TN < <(signup)                 # sesión anónima SIN identidad
for t in "$TA" "$TB" "$TC" "$TD" "$TN"; do
  [[ "$t" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "❌ Preparación fallida: $t"; exit 1; }
done
echo "Preparadas 4 identidades ficticias (A, B, C, D) y 1 sesión sin identidad (N)."

# ── Conversaciones ───────────────────────────────────────────────────────────────────────────
members_json() { local out="" m; for m in "$@"; do out="$out${out:+,}{\"stringValue\":\"$m\"}"; done; echo "$out"; }
# conv_commit token cid "m0 m1" createdBy [campos extra] [transform: yes|no]
conv_commit() {
  local tok=$1 cid=$2 mem=$3 by=$4 extra=${5:-} tr=${6:-yes} trans=""
  # shellcheck disable=SC2086
  local mj; mj=$(members_json $mem)
  [[ "$tr" == yes ]] && trans=',"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}]'
  req "$tok" POST "$BASE:commit" "{\"writes\":[{\"update\":{\"name\":\"$DB/documents/conversations/$cid\",\"fields\":{\"members\":{\"arrayValue\":{\"values\":[$mj]}},\"createdBy\":{\"stringValue\":\"$by\"}$extra}}$trans,\"currentDocument\":{\"exists\":false}}]}"
}

section "Orden canónico obligatorio (§4.2)"
check "B–A invertida (dm1_C_A, members [C,A]) sin que exista A–C" 403 "$(conv_commit "$TA" "dm1_${C}_${A}" "$C $A" "$A")"
check "cid invertido con members canónicos (dm1_C_A, members [A,C])" 403 "$(conv_commit "$TA" "dm1_${C}_${A}" "$A $C" "$A")"
check "members invertidos con cid canónico (dm1_A_C, members [C,A])" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$C $A" "$A")"
check "A–A (dm1_A_A)" 403 "$(conv_commit "$TA" "dm1_${A}_${A}" "$A $A" "$A")"
check "Prefijo falso (dm2_A_C)" 403 "$(conv_commit "$TA" "dm2_${A}_${C}" "$A $C" "$A")"
check "Sufijo extra (dm1_A_C_x)" 403 "$(conv_commit "$TA" "dm1_${A}_${C}_x" "$A $C" "$A")"
check "Tres miembros" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$A $C $B" "$A")"
check "Un solo miembro" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$A" "$A")"
check "Miembro sin perfil (A–Z)" 403 "$(conv_commit "$TA" "dm1_${A}_${Z}" "$A $Z" "$A")"
check "createdBy de otro (A crea con createdBy C)" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$A $C" "$C")"
check "Un tercero crea A–D (C, createdBy C)" 403 "$(conv_commit "$TC" "dm1_${D}_${A}" "$D $A" "$C")"
check "Un tercero suplanta a A (C, createdBy A)" 403 "$(conv_commit "$TC" "dm1_${D}_${A}" "$D $A" "$A")"
check "Campo extra" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$A $C" "$A" ',"title":{"stringValue":"x"}')"
check "Sin createdAt" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$A $C" "$A" '' no)"
check "createdAt del cliente" 403 "$(conv_commit "$TA" "dm1_${A}_${C}" "$A $C" "$A" ',"createdAt":{"timestampValue":"2026-01-01T00:00:00Z"}' no)"
check "Sesión sin identidad (N)" 403 "$(conv_commit "$TN" "dm1_${A}_${C}" "$A $C" "$A")"
check "Sin sesión" 403 "$(conv_commit - "dm1_${A}_${C}" "$A $C" "$A")"
check "Creación canónica A–B (dm1_A_B)" 200 "$(conv_commit "$TA" "dm1_${A}_${B}" "$A $B" "$A")"
check "Creación canónica A–C por C (dm1_A_C)" 200 "$(conv_commit "$TC" "dm1_${A}_${C}" "$A $C" "$C")"
check "Orden por bytes: dígito antes que letra (dm1_D_A)" 200 "$(conv_commit "$TA" "dm1_${D}_${A}" "$D $A" "$A")"
check "Orden por bytes: invertida (dm1_A_D)" 403 "$(conv_commit "$TA" "dm1_${A}_${D}" "$A $D" "$A")"
check "Segunda creación de A–B con precondición" "400|403|409" "$(conv_commit "$TB" "dm1_${A}_${B}" "$A $B" "$B")"
code=$(req "$TA" PATCH "$BASE/conversations/dm1_${A}_${B}" "{\"fields\":{\"members\":{\"arrayValue\":{\"values\":[$(members_json "$A" "$B")]}},\"createdBy\":{\"stringValue\":\"$A\"},\"createdAt\":{\"timestampValue\":\"2026-01-01T00:00:00Z\"}}}")
check "Sobrescribir A–B sin precondición (update)" 403 "$code"
check "Borrar A–B" 403 "$(req "$TA" DELETE "$BASE/conversations/dm1_${A}_${B}")"

section "Lectura de conversaciones (§4.3)"
check "A lee A–B (miembro)" 200 "$(req "$TA" GET "$BASE/conversations/dm1_${A}_${B}")"
check "B lee A–B (miembro)" 200 "$(req "$TB" GET "$BASE/conversations/dm1_${A}_${B}")"
check "C lee A–B (ajena, existe)" 403 "$(req "$TC" GET "$BASE/conversations/dm1_${A}_${B}")"
check "A lee A–E (propia, no existe) → «no existe»" 404 "$(req "$TA" GET "$BASE/conversations/dm1_${A}_${E}")"
check "C lee A–E (ajena, no existe) → sin filtrar" 403 "$(req "$TC" GET "$BASE/conversations/dm1_${A}_${E}")"
check "A lee un cid malformado que lo contiene (dm1_A)" 403 "$(req "$TA" GET "$BASE/conversations/dm1_${A}")"
check "N (sin identidad) lee A–B" 403 "$(req "$TN" GET "$BASE/conversations/dm1_${A}_${B}")"
check "Sin sesión lee A–B" 403 "$(req - GET "$BASE/conversations/dm1_${A}_${B}")"

conv_query() { # token qsymId|"" → código; documentos en $WORK/body
  local where=""
  [[ -n "$2" ]] && where=",\"where\":{\"fieldFilter\":{\"field\":{\"fieldPath\":\"members\"},\"op\":\"ARRAY_CONTAINS\",\"value\":{\"stringValue\":\"$2\"}}}"
  req "$1" POST "$BASE:runQuery" "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"conversations\"}]$where,\"orderBy\":[{\"field\":{\"fieldPath\":\"createdAt\"},\"direction\":\"DESCENDING\"}]}}"
}
ndocs() { jq '[.[] | select(.document)] | length' "$WORK/body"; }
code=$(conv_query "$TA" "$A"); check "Lista de A (members array-contains A, createdAt desc)" 200 "$code"
[[ "$code" == 200 ]] && check "La lista de A tiene sus 3 conversaciones" 3 "$(ndocs)"
check "Lista sin filtro" 403 "$(conv_query "$TA" "")"
check "A consulta la lista de B" 403 "$(conv_query "$TA" "$B")"
check "N consulta su lista" 403 "$(conv_query "$TN" "$A")"

section "Creaciones concurrentes de la misma pareja (§4.3)"
for i in 1 2 3 4 5 6 7 8 9 10; do
  if (( i % 2 )); then t=$TB; by=$B; else t=$TC; by=$C; fi
  ( curl -sS -g -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' -H "Authorization: Bearer $t" \
      --data-binary "{\"writes\":[{\"update\":{\"name\":\"$DB/documents/conversations/dm1_${B}_${C}\",\"fields\":{\"members\":{\"arrayValue\":{\"values\":[$(members_json "$B" "$C")]}},\"createdBy\":{\"stringValue\":\"$by\"}}},\"updateTransforms\":[{\"fieldPath\":\"createdAt\",\"setToServerValue\":\"REQUEST_TIME\"}],\"currentDocument\":{\"exists\":false}}]}" \
      "$BASE:commit" >"$WORK/conc.$i" 2>/dev/null || echo 000 >"$WORK/conc.$i" ) &
done
wait
ok200=$(cat "$WORK"/conc.* | grep -c '^200$' || true)
check "10 creaciones simultáneas de B–C → exactamente 1 confirmada" 1 "$ok200"
echo "   códigos: $(cat "$WORK"/conc.* | tr '\n' ' ')"
code=$(conv_query "$TB" "$B")
[[ "$code" == 200 ]] && check "B ve una sola B–C" 1 "$(jq "[.[] | select(.document.name | endswith(\"dm1_${B}_${C}\"))] | length" "$WORK/body")"

# ── Mensajes ─────────────────────────────────────────────────────────────────────────────────
mk() { # prefijo sufijo → ULID de 26 caracteres rellenado con ceros
  local z=$((26 - ${#1} - ${#2})); printf '%s%s%s' "$1" "$(printf "%${z}s" '' | tr ' ' 0)" "$2"
}
# msg_write token cid mid sender cuerpoJSON [campos extra] [transform yes|no] → escritura (objeto JSON)
msg_write() {
  local trans=""
  [[ "${7:-yes}" == yes ]] && trans=',"updateTransforms":[{"fieldPath":"createdAt","setToServerValue":"REQUEST_TIME"}]'
  printf '{"update":{"name":"%s/documents/conversations/%s/messages/%s","fields":{"senderId":{"stringValue":"%s"},"body":{"stringValue":%s},"clientCreatedAt":{"timestampValue":"2026-12-08T00:00:00Z"}%s}}%s,"currentDocument":{"exists":false}}' \
    "$DB" "$2" "$3" "$4" "$5" "${6:-}" "$trans"
}
msg() { # token cid mid sender cuerpoJSON [extra] [transform]
  req "$1" POST "$BASE:commit" "{\"writes\":[$(msg_write "$@")]}"
}
AB="dm1_${A}_${B}"
M1=$(mk 01JF 1); M2=$(mk 01JF 2); MAX=7ZZZZZZZZZZZZZZZZZZZZZZZZZ
[[ ${#M1} -eq 26 && ${#MAX} -eq 26 ]] || { echo "❌ ULID de prueba mal formado"; exit 1; }

section "Identificadores ULID de 128 bits (§15 P1)"
check "ULID válido (A)" 200 "$(msg "$TA" "$AB" "$M1" "$A" '"Hola B"')"
check "ULID válido (B)" 200 "$(msg "$TB" "$AB" "$M2" "$B" '"Hola A"')"
check "ULID máximo 7ZZ…Z" 200 "$(msg "$TA" "$AB" "$MAX" "$A" '"máximo"')"
check "ULID 800…0 (129 bits)" 403 "$(msg "$TA" "$AB" "$(mk 8 0)" "$A" '"x"')"
check "ULID ZZZ…Z (130 bits)" 403 "$(msg "$TA" "$AB" ZZZZZZZZZZZZZZZZZZZZZZZZZZ "$A" '"x"')"
check "ULID en minúsculas" 403 "$(msg "$TA" "$AB" "$(mk 01jf 3)" "$A" '"x"')"
for bad in I L O U; do check "ULID con $bad" 403 "$(msg "$TA" "$AB" "$(mk "01J$bad" 4)" "$A" '"x"')"; done
check "ULID de 25 caracteres" 403 "$(msg "$TA" "$AB" "${M1:1}" "$A" '"x"')"
check "ULID de 27 caracteres" 403 "$(msg "$TA" "$AB" "${M1}0" "$A" '"x"')"

section "Autoría, pertenencia y campos (§5.2)"
check "A suplanta a B (senderId B)" 403 "$(msg "$TA" "$AB" "$(mk 01JF 10)" "$B" '"x"')"
check "C (no miembro) escribe en A–B" 403 "$(msg "$TC" "$AB" "$(mk 01JF 11)" "$C" '"x"')"
check "N (sin identidad) escribe en A–B" 403 "$(msg "$TN" "$AB" "$(mk 01JF 12)" "$A" '"x"')"
check "Escribir en una conversación inexistente (A–E)" 403 "$(msg "$TA" "dm1_${A}_${E}" "$(mk 01JF 13)" "$A" '"x"')"
check "Campo extra" 403 "$(msg "$TA" "$AB" "$(mk 01JF 14)" "$A" '"x"' ',"edited":{"booleanValue":true}')"
check "createdAt del cliente" 403 "$(msg "$TA" "$AB" "$(mk 01JF 15)" "$A" '"x"' ',"createdAt":{"timestampValue":"2026-01-01T00:00:00Z"}' no)"
check "Sin createdAt" 403 "$(msg "$TA" "$AB" "$(mk 01JF 16)" "$A" '"x"' '' no)"
code=$(req "$TA" POST "$BASE:commit" "{\"writes\":[{\"update\":{\"name\":\"$DB/documents/conversations/$AB/messages/$(mk 01JF 17)\",\"fields\":{\"senderId\":{\"stringValue\":\"$A\"},\"body\":{\"stringValue\":\"x\"}}},\"updateTransforms\":[{\"fieldPath\":\"createdAt\",\"setToServerValue\":\"REQUEST_TIME\"}],\"currentDocument\":{\"exists\":false}}]}")
check "Sin clientCreatedAt" 403 "$code"
check "clientCreatedAt que no es fecha" 403 "$(req "$TA" POST "$BASE:commit" "{\"writes\":[$(msg_write "$TA" "$AB" "$(mk 01JF 18)" "$A" '"x"' | sed 's/"clientCreatedAt":{"timestampValue":"2026-12-08T00:00:00Z"}/"clientCreatedAt":{"stringValue":"ayer"}/')]}")"
code=$(req "$TA" PATCH "$BASE/conversations/$AB/messages/$M1" "{\"fields\":{\"senderId\":{\"stringValue\":\"$A\"},\"body\":{\"stringValue\":\"editado\"},\"clientCreatedAt\":{\"timestampValue\":\"2026-12-08T00:00:00Z\"},\"createdAt\":{\"timestampValue\":\"2026-12-08T00:00:00Z\"}}}")
check "Editar un mensaje (update)" 403 "$code"
check "Reenvío con el mismo ID (precondición)" "400|403|409" "$(msg "$TA" "$AB" "$M1" "$A" '"Hola B"')"
check "Borrar un mensaje" 403 "$(req "$TA" DELETE "$BASE/conversations/$AB/messages/$M1")"

section "Límites de texto y bytes exactos (§5.3, §15 P4)"
emoji='😀'; big=""; for _ in $(seq 1 4096); do big="$big$emoji"; done
check "Cuerpo vacío" 403 "$(msg "$TA" "$AB" "$(mk 01JF 20)" "$A" '""')"
check "Cuerpo de 1 byte" 200 "$(msg "$TA" "$AB" "$(mk 01JF 21)" "$A" '"a"')"
check "Cuerpo de exactamente 16 384 bytes (4 096 emoji)" 200 "$(msg "$TA" "$AB" "$(mk 01JF 22)" "$A" "\"$big\"")"
check "Cuerpo de 16 385 bytes" 403 "$(msg "$TA" "$AB" "$(mk 01JF 23)" "$A" "\"${big}a\"")"
check "Cuerpo con U+0000" 403 "$(msg "$TA" "$AB" "$(mk 01JF 24)" "$A" '"a\u0000b"')"
check "Cuerpo que no es texto" 403 "$(req "$TA" POST "$BASE:commit" "{\"writes\":[$(msg_write "$TA" "$AB" "$(mk 01JF 25)" "$A" '"x"' | sed 's/"body":{"stringValue":"x"}/"body":{"integerValue":"1"}/')]}")"
check "Cuerpo RTL con controles bidireccionales" 200 "$(msg "$TA" "$AB" "$(mk 01JF 26)" "$A" '"‫שלום‬"')"
check "Mensaje NFC (é = U+00E9)" 200 "$(msg "$TA" "$AB" "$(mk 01JF 27)" "$A" '"Café"')"
check "Mensaje NFD (e + U+0301)" 200 "$(msg "$TA" "$AB" "$(mk 01JF 28)" "$A" '"Café"')"
hexof() { req "$TB" GET "$BASE/conversations/$AB/messages/$1" >/dev/null; jq -j '.fields.body.stringValue' "$WORK/body" | od -An -tx1 | tr -s ' \n' ' ' | sed 's/^ //;s/ $//'; }
check "NFC se conserva byte a byte" "43 61 66 c3 a9" "$(hexof "$(mk 01JF 27)")"
check "NFD se conserva byte a byte" "43 61 66 65 cc 81" "$(hexof "$(mk 01JF 28)")"
req "$TB" GET "$BASE/conversations/$AB/messages/$(mk 01JF 22)" >/dev/null
check "El cuerpo de 16 384 bytes vuelve íntegro" 16384 "$(jq -j '.fields.body.stringValue' "$WORK/body" | wc -c | tr -d ' ')"

section "Lectura, orden determinista y cursores (§2, §6.3)"
check "B lee un mensaje de A" 200 "$(req "$TB" GET "$BASE/conversations/$AB/messages/$M1")"
check "C lee un mensaje de A–B" 403 "$(req "$TC" GET "$BASE/conversations/$AB/messages/$M1")"
check "N lee un mensaje de A–B" 403 "$(req "$TN" GET "$BASE/conversations/$AB/messages/$M1")"
# Tres mensajes en el MISMO commit comparten request.time: el empate se resuelve por ID.
T1=$(mk 01JG 3); T2=$(mk 01JG 2); T3=$(mk 01JG 1)
tie_code=$(req "$TA" POST "$BASE:commit" \
  "{\"writes\":[$(msg_write "$TA" "$AB" "$T1" "$A" '"t3"'),$(msg_write "$TA" "$AB" "$T2" "$A" '"t2"'),$(msg_write "$TA" "$AB" "$T3" "$A" '"t1"')]}")
check "Tres mensajes con la misma hora del servidor (un commit)" 200 "$tie_code"
if [[ "$tie_code" != 200 ]]; then
  echo "   respuesta: $(tr -d '\n' <"$WORK/body" | cut -c1-500)"
  # Diagnóstico: el mismo lote como administrador DEL EMULADOR (sin reglas) distingue reglas de estructura.
  T1=$(mk 01JH 3); T2=$(mk 01JH 2); T3=$(mk 01JH 1)
  admin_tie=$(req owner POST "$BASE:commit" \
    "{\"writes\":[$(msg_write - "$AB" "$T1" "$A" '"t3"'),$(msg_write - "$AB" "$T2" "$A" '"t2"'),$(msg_write - "$AB" "$T3" "$A" '"t1"')]}")
  echo "   diagnóstico: el mismo lote sin reglas (administrador del emulador) → $admin_tie $(tr -d '\n' <"$WORK/body" | cut -c1-300)"
fi
msg_query() { # token [límite] [cursor JSON] → código; documentos en $WORK/body
  local lim="" cur=""
  [[ -n "${2:-}" ]] && lim=",\"limit\":$2"
  [[ -n "${3:-}" ]] && cur=",\"startAt\":{\"values\":$3,\"before\":false}"
  req "$1" POST "$BASE/conversations/$AB:runQuery" "{\"structuredQuery\":{\"from\":[{\"collectionId\":\"messages\"}],\"orderBy\":[{\"field\":{\"fieldPath\":\"createdAt\"},\"direction\":\"ASCENDING\"},{\"field\":{\"fieldPath\":\"__name__\"},\"direction\":\"ASCENDING\"}]$lim$cur}}"
}
check "A consulta los mensajes de A–B" 200 "$(msg_query "$TA")"
jq -r '.[] | select(.document) | .document.name | split("/") | last' "$WORK/body" >"$WORK/all"
check "B consulta los mensajes de A–B" 200 "$(msg_query "$TB")"
jq -r '.[] | select(.document) | .document.name | split("/") | last' "$WORK/body" >"$WORK/all_b"
check "C consulta los mensajes de A–B" 403 "$(msg_query "$TC")"
check "A y B ven el mismo orden" yes "$(cmp -s "$WORK/all" "$WORK/all_b" && echo yes || echo no)"
{ grep -E "^($T3|$T2|$T1)$" "$WORK/all" || true; } | tr '\n' ' ' >"$WORK/tie"
check "Empate de hora resuelto por ID ascendente" "$T3 $T2 $T1 " "$(cat "$WORK/tie")"
# Páginas de 2 con cursor (createdAt, __name__) estrictamente posterior: sin huecos ni repetidos.
: >"$WORK/paged"; cursor=""; pages=0
while :; do
  code=$(msg_query "$TA" 2 "$cursor"); [[ "$code" == 200 ]] || { check "Página con cursor" 200 "$code"; break; }
  n=$(ndocs); [[ "$n" -eq 0 ]] && break
  jq -r '.[] | select(.document) | .document.name | split("/") | last' "$WORK/body" >>"$WORK/paged"
  cursor=$(jq -c '[.[] | select(.document)] | last | .document | [{"timestampValue": .fields.createdAt.timestampValue}, {"referenceValue": .name}]' "$WORK/body")
  pages=$((pages + 1)); [[ $pages -gt 50 ]] && break
done
check "Paginación por cursor = consulta completa ($(wc -l <"$WORK/all" | tr -d ' ') mensajes, $pages páginas)" yes \
  "$(cmp -s "$WORK/all" "$WORK/paged" && echo yes || echo no)"

echo
echo "Resultado: $pass correctas, $fail fallidas"
[[ $fail -eq 0 ]]
