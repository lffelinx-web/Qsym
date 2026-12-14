#!/usr/bin/env bash
# Valida las protecciones de scripts/remote/smoke-test.sh SIN ninguna petición remota.
#
# Aislamiento de red, por capas:
#  1. Un «curl» trampa va primero en el PATH. Registra cualquier invocación y falla sin
#     conectar. Antes de cada caso se comprueba que «curl» resuelve a la trampa.
#  2. Proxys HTTP/HTTPS hacia 127.0.0.1:9 (puerto cerrado): si algo llegase a usar
#     un curl real, no saldría del equipo.
#  3. Los casos simulados usan destinos .invalid (RFC 2606), que nunca resuelven.
# Resultado esperado: todos los casos ✅ y la trampa solo registra los destinos del
# caso «--remote» (que demuestra que ese modo es el único que llama a curl).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
smoke="$here/../smoke-test.sh"
mock="$here/mock-transport.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/qsym-guards.XXXXXXXX")
trap 'rc=$?; rm -rf -- "$T"; exit "$rc"' EXIT   # conserva el código (bash 3.2)

mkdir -p "$T/bin"
cat >"$T/bin/curl" <<'TRAP'
#!/usr/bin/env bash
# Trampa: nunca conecta.
if [[ "${1:-}" == "--version" ]]; then echo "curl 8.0.0 (trampa)"; exit 0; fi
for a in "$@"; do [[ "$a" =~ ^https?:// ]] && echo "$a" >>"$QSYM_TRIPWIRE_LOG"; done
exit 97
TRAP
chmod +x "$T/bin/curl"
export PATH="$T/bin:$PATH" QSYM_TRIPWIRE_LOG="$T/tripwire.log"
# El registro local para Q-R de los casos --remote queda en el temporal de la prueba, nunca en $HOME.
export QSYM_SMOKE_RECORD_DIR="$T/records"
export HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9 NO_PROXY="" no_proxy=""
: >"$QSYM_TRIPWIRE_LOG"

pass=0; fail=0
ok()  { echo "✅ $1"; pass=$((pass+1)); }
bad() { echo "❌ $1"; fail=$((fail+1)); }
guard_path() { [[ "$(command -v curl)" == "$T/bin/curl" ]] || { echo "⛔ curl no resuelve a la trampa; se aborta."; exit 1; }; }
tripwire_count() { wc -l <"$QSYM_TRIPWIRE_LOG" | tr -d ' '; }
plist() { # project, bundle → ruta de un plist ficticio
  local f="$T/$1.plist"
  printf '<plist><dict>\n<key>API_KEY</key>\n<string>FAKE_KEY_NOT_REAL</string>\n<key>PROJECT_ID</key>\n<string>%s</string>\n<key>BUNDLE_ID</key>\n<string>%s</string>\n</dict></plist>\n' "$1" "$2" >"$f"
  echo "$f"
}
run() { # nombre, código esperado, [args…] → ejecuta y comprueba código y que la trampa no se dispare
  local name="$1" want="$2"; shift 2
  guard_path; local before; before=$(tripwire_count)
  set +e; bash "$smoke" "$@" >"$T/out" 2>&1; local got=$?; set -e
  local after; after=$(tripwire_count)
  if [[ "$got" == "$want" && "$after" == "$before" ]]; then ok "$name (salida $got, 0 peticiones)"
  else bad "$name (salida $got, esperado $want; peticiones a curl: $((after-before)))"; sed 's/^/     /' "$T/out"; fi
}

echo "== Sin --remote nunca se contacta Google"
run "Plist sin --remote se rechaza" 2 "$(plist lfaz-qsym-dev com.lfaz.qsym)" --expect identity
run "Sin argumentos muestra la ayuda" 2
run "--remote con otro proyecto se rechaza" 2 --remote "$(plist otro-proyecto com.lfaz.qsym)" --expect identity
run "--remote con otro bundle se rechaza" 2 --remote "$(plist lfaz-qsym-dev com.otra.app)" --expect identity
QSYM_SMOKE_MOCK=1 run "--remote con QSYM_SMOKE_MOCK definido se rechaza" 2 --remote "$(plist lfaz-qsym-dev com.lfaz.qsym)" --expect identity
run "--remote con argumentos sobrantes se rechaza" 2 --remote "$(plist lfaz-qsym-dev com.lfaz.qsym)" --expect identity extra

echo "== El modo simulado exige su transporte"
run "--mock sin transporte se detiene" 3 --mock "$T/no-existe.sh" --expect identity
printf '#!/usr/bin/env bash\n# QSYM-MOCK-TRANSPORT\n' >"$T/no-ejecutable.sh"
run "--mock con transporte que no responde se detiene" 3 --mock "$T/mudo.sh" --expect identity
run "--mock con el curl del sistema (sin marca) se detiene" 3 --mock "$T/bin/curl" --expect identity

echo "== El emulador solo en el bucle local"
QSYM_EMULATOR_HOST=firestore.googleapis.com run "--emulator hacia googleapis.com se rechaza" 2 --emulator --expect identity
QSYM_EMULATOR_HOST=10.0.0.5 run "--emulator hacia otra máquina se rechaza" 2 --emulator --expect identity

echo "== Ensayos simulados completos"
for rules in identity deny-all; do
  st=$(mktemp -d "$T/state.XXXX")
  guard_path; before=$(tripwire_count)
  set +e
  QSYM_MOCK_STATE="$st" QSYM_MOCK_LOG="$st/args" QSYM_MOCK_RULES="$rules" \
    bash "$smoke" --mock "$mock" --expect "$rules" >"$st/out" 2>&1; got=$?
  set -e
  summary=$(grep -E "^Resultado" "$st/out" || true)
  leaks=$(cat "$st/out" "$st/args" | grep -c "MOCK_TOKEN_SECRET\|demo-mock" || true)
  if [[ $got -eq 0 && "$(tripwire_count)" == "$before" && "$leaks" == 0 ]]; then
    ok "Simulado «${rules}»: ${summary#Resultado: } · 0 peticiones reales · 0 secretos en salida o argumentos"
  else
    bad "Simulado «${rules}»: salida $got, secretos $leaks"; sed 's/^/     /' "$st/out"
  fi
done

echo "== Limpieza ante interrupción"
count_tmp() { local n=0 d; for d in "$TMPDIR"/qsym-smoke.*; do [[ -e "$d" ]] && n=$((n+1)); done; echo "$n"; }
st=$(mktemp -d "$T/state.XXXX"); export TMPDIR="$T/tmp"; mkdir -p "$TMPDIR"
QSYM_MOCK_STATE="$st" QSYM_MOCK_SLEEP=3 bash "$smoke" --mock "$mock" --expect identity >/dev/null 2>&1 & pid=$!
for _ in $(seq 1 50); do [[ $(count_tmp) -gt 0 ]] && break; sleep 0.1; done
during=$(count_tmp)
kill -TERM "$pid"; set +e; wait "$pid"; code=$?; set -e
for _ in $(seq 1 50); do [[ $(count_tmp) -eq 0 ]] && break; sleep 0.1; done
after=$(count_tmp)
[[ "$during" == 1 && "$after" == 0 ]] && ok "TERM durante la ejecución: salida $code, temporales $during → $after" \
  || bad "TERM: temporales $during → $after"
unset TMPDIR

echo "== --remote es el único modo que llama a curl (interceptado por la trampa)"
guard_path; before=$(tripwire_count)
set +e; bash "$smoke" --remote "$(plist lfaz-qsym-dev com.lfaz.qsym)" --expect identity >"$T/out" 2>&1; set -e
hosts=$(tail -n +"$((before+1))" "$QSYM_TRIPWIRE_LOG" | sed -E 's#^(https?://[^/]+/[^/]*/?[^/]*/?[^/]*/?[^/]*).*#\1#' | sort -u)
if [[ -n "$hosts" ]] && ! grep -vqE '^https://(firestore\.googleapis\.com/v1/projects/lfaz-qsym-dev|identitytoolkit\.googleapis\.com/v1/accounts:signUp)' <<<"$hosts"; then
  ok "--remote: $(($(tripwire_count)-before)) intentos, todos hacia lfaz-qsym-dev o Auth, interceptados sin conectar"
else
  bad "--remote: destinos inesperados"; echo "$hosts"
fi

echo "== Autocomprobación del script"
guard_path; set +e; bash "$smoke" --self-test >"$T/out" 2>&1; got=$?; set -e
[[ $got -eq 0 ]] && ok "--self-test: $(grep -E '^Resultado' "$T/out" | sed 's/Resultado: //')" || { bad "--self-test"; cat "$T/out"; }

echo "Resultado: $pass correctas, $fail fallidas"
[[ $fail -eq 0 ]]
