#!/usr/bin/env bash
# Demuestra que scripts/remote/smoke-test.sh se detiene en el PRIMER resultado inesperado y que no
# envía ninguna petición después (docs/PROPOSAL-001-C5-Q3-FAIL-FAST.md).
#
# Uso:
#   test-smoke-fail-fast.sh --offline
#       Nivel A, sin red ni emulador (macOS, Linux y Git Bash de Windows):
#       · el modo --remote REAL con un curl guionizado que nunca conecta;
#       · el modo --mock con mock-transport.sh, en todas sus posiciones;
#       · interrupción (TERM), conservación del registro local y guarda de documentos.
#   test-smoke-fail-fast.sh --emulator identity|messaging|deny-all
#       Nivel B, dentro de «firebase emulators:exec» con las reglas del modo: barrido de posiciones.
#
# Variables: QSYM_TEST_BASH (intérprete con el que se ejecuta smoke-test.sh, p. ej. /bin/bash 3.2),
#            QSYM_SMOKE_UNDER_TEST (script que se prueba; por defecto el del repositorio).
#
# En cada caso se inyecta UN fallo en la petición k y se exige: la salida esperada (5, 6 o 7),
# exactamente k peticiones (0 posteriores), el número exacto de ✅ previos, la comprobación que falla,
# la línea DETENIDO, el registro local para Q-R, la limpieza de temporales y ninguna fuga del UID,
# el token, la clave ni los datos «canario» del cuerpo de error.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
smoke="${QSYM_SMOKE_UNDER_TEST:-$here/../smoke-test.sh}"
injector="$here/fault-injector.sh"
mock="$here/mock-transport.sh"
B="${QSYM_TEST_BASH:-bash}"
T=$(mktemp -d "${TMPDIR:-/tmp}/qsym-ff.XXXXXXXX")
trap 'rc=$?; rm -rf -- "$T"; exit "$rc"' EXIT   # conserva el código (bash 3.2)
REAL_CURL=$(command -v curl || true)

pass=0; fail=0
ok()  { echo "✅ $1"; pass=$((pass+1)); }
bad() { echo "❌ $1"; fail=$((fail+1)); }

# Aislamiento de red: proxys hacia un puerto cerrado. Los curl de los casos son envoltorios del inyector.
export HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9

# --- Tablas de comprobaciones, en orden: tipo;códigos aceptados;descripción -------------------------
# R = la comprobación evalúa una petición HTTP (una posición k). L = comprobación sin petición.
rows_prefix() { cat <<'EOF'
R;403;Sin sesión: lectura de perfil
R;403;Sin sesión: listado de perfiles
R;403;Sin sesión: escritura de reserva
R;403;Sin sesión: registro completo
R;200;Alta anónima en Firebase Auth
EOF
}
rows_deny() { cat <<'EOF'
R;403;Con sesión: lectura de perfil
R;403;Con sesión: lectura de la propia asociación
R;403;Con sesión: listado de perfiles
R;403;Con sesión: listado de reservas
R;403;Con sesión: escritura de reserva
R;403;Con sesión: registro completo
EOF
}
rows_identity_common() { cat <<'EOF'
R;404;Con sesión: lectura exacta de perfil inexistente
R;403;Con sesión: listado de perfiles
R;403;Con sesión: lectura de asociación ajena
R;403;Con sesión: escritura parcial (solo reserva)
R;200;Registro atómico de identidad de humo
R;200;Búsqueda exacta por nombre de usuario
R;400|403|409;Segundo registro, misma sesión, otro QSym ID (como la app)
R;403;Segundo registro, misma sesión, otro QSym ID (sobrescribiendo la asociación)
R;404;No quedó perfil del segundo registro
R;404;No quedó reserva del segundo registro
R;200;La asociación sigue apuntando al primer QSym ID
EOF
}
rows_identity_only() { cat <<'EOF'
R;403;Mensajería no habilitada: lectura de conversación propia inexistente
R;403|400 \([A-Z_]*\);Mensajería no habilitada: listado de conversaciones propias
EOF
}
rows_messaging_only() { cat <<'EOF'
R;200;Segunda alta anónima (identidad B de humo)
R;200;Registro atómico de la identidad B de humo
R;404;A lee su conversación con B antes de crearla → «no existe»
R;200;A abre la conversación con B (orden canónico, hora del servidor)
R;200;B lee la conversación
R;200;Lista de A (array-contains + createdAt desc: índice compuesto)
L;1;La lista de A contiene la conversación
R;200;A envía un mensaje ficticio (ULID, transacción con precondición)
R;200;B lee el mensaje con el texto exacto
R;200;B consulta los mensajes (createdAt, __name__ ascendente: puesta al día)
L;1;La consulta ascendente devuelve 1 mensaje
R;200;B consulta los mensajes (createdAt, __name__ descendente: historial)
L;1;La consulta descendente devuelve 1 mensaje
R;403;B escribe como A (suplantación)
R;403;A edita su mensaje
R;403;A borra su mensaje
R;403;B borra la conversación
R;403;Sin sesión: lectura del mensaje
R;403;A lee una conversación ajena inexistente (sin filtrar)
R;403;A consulta los mensajes de todas las conversaciones (grupo)
EOF
}
load_rows() { # modo → ROW_KIND, ROW_RX, ROW_DESC (1…NROWS) y REQ_ROW (posición k → fila)
  ROW_KIND=(); ROW_RX=(); ROW_DESC=(); REQ_ROW=(); NROWS=0; NREQ=0
  local k rx d
  while IFS=';' read -r k rx d; do
    NROWS=$((NROWS+1)); ROW_KIND[NROWS]="$k"; ROW_RX[NROWS]="$rx"; ROW_DESC[NROWS]="$d"
    if [[ "$k" == R ]]; then NREQ=$((NREQ+1)); REQ_ROW[NREQ]=$NROWS; fi
  done < <(rows_for "$1")
}
# Función aparte: bash 3.2 no analiza un «case» dentro de una sustitución de proceso.
rows_for() {
  case "$1" in
    deny-all) rows_prefix; rows_deny ;;
    identity) rows_prefix; rows_identity_common; rows_identity_only ;;
    messaging) rows_prefix; rows_identity_common; rows_messaging_only ;;
  esac
}
flip_code() { # fila → un código FUERA del conjunto aceptado (200 si no lo acepta; si no, 403)
  if [[ 200 =~ ^(${ROW_RX[$1]})$ ]]; then echo 403; else echo 200; fi
}

# --- Transportes ---------------------------------------------------------------------------------------
mkdir -p "$T/rbin" "$T/ebin"
# Curl guionizado para el modo --remote: responde como las reglas de identidad y NUNCA conecta.
cat >"$T/fake-remote.sh" <<'EOF'
#!/usr/bin/env bash
out=""; url=""; prev=""; auth=0
for a in "$@"; do
  [[ "$prev" == -o ]] && out="$a"
  [[ "$prev" == -H && "$a" == @*auth*.header ]] && auth=1
  [[ "$a" =~ ^https?:// ]] && url="$a"; prev="$a"
done
case "$url" in
  https://identitytoolkit.googleapis.com/v1/accounts:signUp)
    printf '{\n  "idToken": "eyJhbGciOiJSUzI1NiJ9.CANARYremotePayload.CANARYremoteSig",\n  "localId": "CanaryRemoteUid0123456789abc"\n}' >"$out"; printf 200 ;;
  https://firestore.googleapis.com/v1/projects/lfaz-qsym-dev/*)
    if [[ $auth == 1 && "$url" == */profiles/0000000000000000 ]]; then printf 404; else printf 403; fi ;;
  *) exit 90 ;;
esac
EOF
printf '#!/usr/bin/env bash\nQSYM_FI_NEXT="%s" exec bash "%s" "$@"\n' "$T/fake-remote.sh" "$injector" >"$T/rbin/curl"
# Hacia el emulador, el inyector solo reenvía al bucle local, y solo el bucle local queda fuera del proxy cerrado.
printf '#!/usr/bin/env bash\nNO_PROXY=127.0.0.1,localhost,::1 no_proxy=127.0.0.1,localhost,::1 QSYM_FI_LOOPBACK_ONLY=1 QSYM_FI_NEXT="%s" exec bash "%s" "$@"\n' "$REAL_CURL" "$injector" >"$T/ebin/curl"
printf '#!/usr/bin/env bash\n# QSYM-MOCK-TRANSPORT\nQSYM_FI_NEXT="%s" exec bash "%s" "$@"\n' "$mock" "$injector" >"$T/mock-fi.sh"
chmod +x "$T/fake-remote.sh" "$T/rbin/curl" "$T/ebin/curl" "$T/mock-fi.sh"
printf '<plist><dict>\n<key>API_KEY</key>\n<string>AIzaSyFAKEplistKEY000000</string>\n<key>PROJECT_ID</key>\n<string>lfaz-qsym-dev</string>\n<key>BUNDLE_ID</key>\n<string>com.lfaz.qsym</string>\n</dict></plist>\n' >"$T/fake.plist"

# --- Ejecución de un caso -----------------------------------------------------------------------------
CASE=0
run_smoke() { # transporte (remote|mock|emulator), modo, tipo, k, [código]
  local tr="$1" mode="$2"; CASE=$((CASE+1)); D="$T/c$CASE"; mkdir -p "$D/tmp" "$D/rec" "$D/st"
  : >"$D/st/secrets"
  printf '%s\n' 'AIzaSyCANARYcanary0000000' 'persona.canario@example.com' 'AIzaSyFAKEplistKEY000000' \
    'MOCK_TOKEN_SECRET' 'mockuid123' 'demo-mock' 'CanaryRemoteUid0123456789abc' 'CANARYremotePayload' >"$D/st/fixed-secrets"
  local -a args
  case "$tr" in
    remote)   args=(--remote "$T/fake.plist" --expect "$mode"); P="$T/rbin:$PATH" ;;
    emulator) args=(--emulator --expect "$mode"); P="$T/ebin:$PATH" ;;
    mock)     args=(--mock "$T/mock-fi.sh" --expect "$mode"); P="$PATH"; mkdir -p "$D/mock" ;;
  esac
  set +e
  ( export PATH="$P" TMPDIR="$D/tmp" QSYM_SMOKE_RECORD_DIR="$D/rec" QSYM_FI_STATE="$D/st" \
      QSYM_FI_AT="${4:-}" QSYM_FI_KIND="${3:-none}" QSYM_FI_CODE="${5:-}" QSYM_MOCK_STATE="$D/mock" QSYM_MOCK_RULES="$mode"
    "$B" "$smoke" "${args[@]}" ) >"$D/out" 2>&1
  RC=$?
  set -e
  REQS=$(cat "$D/st/count" 2>/dev/null || echo 0)
}
count_glob() { local n=0 g; for g in $1; do [[ -e "$g" ]] && n=$((n+1)); done; echo "$n"; }
leaks() { # nº de secretos (capturados o fijos) presentes en la salida o en el registro
  local f n=0
  # Cada secreto y, si es largo, también su prefijo de 10 caracteres: un recorte no debe dejar fragmentos.
  cat "$D/st/secrets" "$D/st/fixed-secrets" | tr -d '\r' \
    | awk 'length($0) >= 6 { print } length($0) >= 16 { print substr($0, 1, 10) }' | sort -u >"$D/st/all-secrets"
  for f in "$D/out" "$D"/rec/*; do
    [[ -f "$f" ]] || continue
    n=$((n + $(grep -cFf "$D/st/all-secrets" "$f" || true)))
  done
  echo "$n"
}
verify() { # etiqueta, salida, ✅ esperadas, ❌ esperadas, descripción que falla («» = ninguna), k, [canario]
  local label="$1" erc="$2" epass="$3" ex="$4" desc="$5" k="$6" canary="${7:-}" why=""
  local got_pass got_x rec_n tmp_left lk
  got_pass=$(grep -c '^✅ ' "$D/out" || true); got_x=$(grep -c '^❌ ' "$D/out" || true)
  rec_n=$(count_glob "$D/rec/*")
  tmp_left=$(count_glob "$D/tmp/qsym-smoke.*")
  lk=$(leaks)
  [[ "$RC" == "$erc" ]] || why+=" salida ${RC}≠${erc};"
  [[ "$REQS" == "$k" ]] || why+=" peticiones ${REQS}≠${k} ($((REQS-k)) después del fallo);"
  [[ "$got_pass" == "$epass" ]] || why+=" ✅ ${got_pass}≠${epass};"
  [[ "$got_x" == "$ex" ]] || why+=" ❌ ${got_x}≠${ex};"
  grep -q 'DETENIDO' "$D/out" || why+=" sin DETENIDO;"
  if [[ -n "$desc" ]]; then
    if [[ "$ex" == 1 ]]; then grep -qF "❌ ${desc} → " "$D/out" || why+=" no falla «${desc}»;"
    else grep -F '⛔' "$D/out" | grep -qF "«${desc}»" || why+=" el ⛔ no nombra «${desc}»;"; fi
  fi
  [[ "$lk" == 0 ]] || why+=" $lk fugas;"
  [[ "$rec_n" == 1 ]] && grep -q "DETENIDO (salida $erc)" "$D"/rec/* && grep -q "fin: salida $erc" "$D"/rec/* || why+=" registro local incompleto;"
  [[ "$tmp_left" == 0 ]] || why+=" temporales sin borrar;"
  if [[ -n "$canary" ]]; then
    grep -q 'Fallo simulado' "$D/out" && grep -q '«uid»' "$D/out" && grep -q '«clave»' "$D/out" && grep -q '«correo»' "$D/out" \
      || why+=" el mensaje del servidor no se mostró depurado;"
  fi
  if [[ -z "$why" ]]; then ok "$label → salida $RC, $REQS peticiones (0 después), $got_pass ✅ previas, 0 fugas"
  else bad "$label →${why}"; sed 's/^/     /' "$D/out" | tail -6; fi
}
inject() { # transporte, modo, tipo, k, [desplazamiento: 0 = falla la fila de k, 1 = la siguiente, H = parada sin ❌]
  local tr="$1" mode="$2" kind="$3" k="$4" off="${5:-0}" row erc epass ex desc code="" canary=""
  row=${REQ_ROW[$k]}
  case "$kind" in
    429|500|503) erc=7; epass=$((row-1)); ex=0; desc="${ROW_DESC[$row]}"; canary=1 ;;
    flip) code=$(flip_code "$row"); erc=6; epass=$((row-1)); ex=1; desc="${ROW_DESC[$row]}"; canary=1 ;;
    noresp) erc=5; epass=$((row-1)); ex=0; desc="${ROW_DESC[$row]}" ;;
    emptybody|docs)
      case "$off" in
        H) erc=6; epass=$row; ex=0; desc="" ;;
        *) erc=6; epass=$((row+off-1)); ex=1; desc="${ROW_DESC[$((row+off))]}" ;;
      esac ;;
  esac
  run_smoke "$tr" "$mode" "$kind" "$k" "$code"
  verify "$tr/$mode · k=$k ($(printf '%s' "${ROW_DESC[$row]}" | cut -c1-48)) · ${kind}${code:+→$code}" "$erc" "$epass" "$ex" "$desc" "$k" "$canary"
}
control() { # transporte, modo: sin inyección; valida además la tabla contra el script
  local tr="$1" mode="$2" why="" i=0 d c line
  run_smoke "$tr" "$mode" none ""
  [[ "$RC" == 0 ]] || why+=" salida $RC;"
  [[ "$REQS" == "$NREQ" ]] || why+=" peticiones ${REQS}≠${NREQ};"
  grep -q '^❌ ' "$D/out" && why+=" hay ❌;"
  while IFS= read -r line; do
    i=$((i+1)); d=$(sed -E 's/^✅ (.*) → [^→]*$/\1/' <<<"$line"); c=$(sed -E 's/^.* → ([^→]*)$/\1/' <<<"$line")
    [[ "$d" == "${ROW_DESC[$i]:-}" ]] || { why+=" fila $i: «${d}» ≠ tabla «${ROW_DESC[$i]:-}»;"; break; }
    [[ "$c" =~ ^(${ROW_RX[$i]})$ ]] || why+=" fila $i: código $c fuera de ${ROW_RX[$i]};"
  done < <(grep '^✅ ' "$D/out")
  [[ "$i" == "$NROWS" ]] || why+=" $i comprobaciones ≠ $NROWS;"
  [[ "$(leaks)" == 0 ]] || why+=" fugas;"
  grep -q "fin: salida 0" "$D"/rec/* 2>/dev/null || why+=" registro local sin cierre;"
  if [[ -z "$why" ]]; then ok "$tr/$mode · control sin inyección → $NROWS comprobaciones ($NREQ peticiones + $((NROWS-NREQ)) sin petición), salida 0"
  else bad "$tr/$mode · control →${why}"; sed 's/^/     /' "$D/out" | tail -8; fi
}

echo "Intérprete de smoke-test.sh: $("$B" --version | head -1)"
echo "Script bajo prueba: ${QSYM_SMOKE_LABEL:-scripts/remote/smoke-test.sh}"

case "${1:-}" in
  --offline)
    SECONDS=0
    echo "== A1 · Modo --remote real con curl guionizado (sin red), identidad, posiciones 1–7"
    load_rows identity
    for k in 1 2 3 4 5 6 7; do for kind in 429 500 503 flip; do inject remote identity "$kind" "$k"; done; done
    inject remote identity noresp 1
    inject remote identity noresp 3
    inject remote identity emptybody 5 H
    echo "   Duración A1: ${SECONDS} s"; SECONDS=0

    for mode in identity deny-all; do
      echo "== A2 · Modo --mock, «${mode}», todas las posiciones"
      load_rows "$mode"
      control mock "$mode"
      for k in $(seq 1 "$NREQ"); do for kind in 429 500 503 flip; do inject mock "$mode" "$kind" "$k"; done; done
      inject mock "$mode" emptybody 5 H
      [[ "$mode" == identity ]] && inject mock identity emptybody 16 0
      echo "   Duración A2 «${mode}»: ${SECONDS} s"; SECONDS=0
    done

    echo "== A3 · Interrupción (TERM) con una petición en curso: registro local para Q-R"
    load_rows identity
    CASE=$((CASE+1)); D="$T/c$CASE"; mkdir -p "$D/tmp" "$D/rec" "$D/st" "$D/mock"; : >"$D/st/secrets"; : >"$D/st/fixed-secrets"
    ( export TMPDIR="$D/tmp" QSYM_SMOKE_RECORD_DIR="$D/rec" QSYM_FI_STATE="$D/st" QSYM_FI_AT=11 QSYM_FI_KIND=hang QSYM_FI_HANG=3 \
        QSYM_MOCK_STATE="$D/mock" QSYM_MOCK_RULES=identity
      exec "$B" "$smoke" --mock "$T/mock-fi.sh" --expect identity ) >"$D/out" 2>&1 & pid=$!
    for _ in $(seq 1 200); do [[ "$(cat "$D/st/count" 2>/dev/null || echo 0)" == 11 ]] && break; sleep 0.1; done
    sleep 0.5; kill -TERM "$pid" 2>/dev/null || true; set +e; wait "$pid"; RC=$?; set -e
    REQS=$(cat "$D/st/count" 2>/dev/null || echo 0)
    rec=$(ls "$D"/rec/* 2>/dev/null | head -1 || true)
    if [[ "$RC" == 143 && "$REQS" == 11 && -n "$rec" ]] && grep -q 'Identidad A prevista' "$rec" && grep -q 'fin: salida 143' "$rec" \
       && ! grep -qF -e MOCK_TOKEN_SECRET -e mockuid123 -e demo-mock "$rec" && [[ -z "$(ls -d "$D"/tmp/qsym-smoke.* 2>/dev/null)" ]]; then
      ok "TERM en la petición 11 → salida 143, 11 peticiones, registro con la identidad A y cierre, sin secretos, temporales borrados"
    else bad "TERM → salida ${RC}, peticiones ${REQS}, registro «${rec}»"; { cat "$rec" 2>/dev/null || true; } | sed "s/^/     /"; fi

    echo "== A4 · Guarda de privacidad de documentos"
    G="$here/../../ci/check-doc-privacy.sh"
    mkdir -p "$T/docs-ok" "$T/docs-bad"
    printf 'Rutas de ejemplo: `C:\\Users\\…`, `/Users/runner/work/x`, `"$QSYM_PLIST"`.\n' >"$T/docs-ok/a.md"
    if "$B" "$G" "$T/docs-ok" >/dev/null 2>&1; then ok "Guarda: un documento sin datos personales pasa"; else bad "Guarda: falso positivo"; fi
    for sample in 'bash x.sh --remote "/c/Users/alguien/Downloads/GoogleService-Info.plist"' 'C:\Users\alguien\Desktop\x' \
                  '/Users/alguien/Library/x' '| Cuenta anónima | UID que empieza por `jlvpXw…` |' 'Identidad de humo: X (cuenta Ab3dE9…)' 'uid: Ab3dE9fGh1JkLmN0pQrStUvWx2Yz'; do
      printf '%s\n' "$sample" >"$T/docs-bad/b.md"
      if "$B" "$G" "$T/docs-bad" >/dev/null 2>&1; then bad "Guarda: no detecta «${sample}»"; else ok "Guarda: detecta «$(cut -c1-50 <<<"$sample")»"; fi
    done
    ;;
  --emulator)
    mode="${2:-}"; [[ "$mode" =~ ^(identity|messaging|deny-all)$ ]] || { echo "Uso: $0 --emulator identity|messaging|deny-all"; exit 2; }
    [[ -n "$REAL_CURL" ]] || { echo "⛔ No hay curl para el emulador."; exit 2; }
    load_rows "$mode"; SECONDS=0
    echo "== B · Emulador, «${mode}»: ${NROWS} comprobaciones, ${NREQ} peticiones"
    control emulator "$mode"
    for k in $(seq 1 "$NREQ"); do inject emulator "$mode" flip "$k"; done
    echo "   flip en las ${NREQ} posiciones: ${SECONDS} s"
    case "$mode" in
      messaging)
        for kind in 429 503; do s0=$SECONDS; for k in $(seq 1 "$NREQ"); do inject emulator messaging "$kind" "$k"; done
          echo "   ${kind} en las ${NREQ} posiciones: $((SECONDS-s0)) s"; done
        for k in 1 5 20 23 "$NREQ"; do inject emulator messaging 500 "$k"; done
        inject emulator messaging emptybody 5 H     # alta anónima A sin sesión
        inject emulator messaging emptybody 17 H    # alta anónima B sin sesión
        inject emulator messaging emptybody 16 0    # asociación sin el QSym ID
        inject emulator messaging emptybody 22 1    # lista vacía → «contiene la conversación»
        inject emulator messaging emptybody 24 0    # mensaje sin el texto exacto
        inject emulator messaging emptybody 25 1    # consulta ascendente vacía
        inject emulator messaging emptybody 26 1    # consulta descendente vacía
        inject emulator messaging noresp 23
        ;;
      identity)
        inject emulator identity docs 18 0          # el listado devuelve documentos
        inject emulator identity emptybody 16 0
        ;;
    esac
    echo "   Duración total «${mode}»: ${SECONDS} s"
    ;;
  *) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

echo "Resultado: $pass correctas, $fail fallidas"
[[ $fail -eq 0 ]]
