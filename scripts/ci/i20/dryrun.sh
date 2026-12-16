#!/usr/bin/env bash
# I-20 · Ensayo de extremo a extremo de run-experiment.sh con casos negativos reproducibles.
#
# Uso (desde la raíz del repositorio): scripts/ci/i20/dryrun.sh [escenario…]
#
# Sustituye SOLO xcodebuild y xcrun por los dobles de scripts/ci/i20/dryrun/bin; el emulador es el
# Firebase Emulator Suite real (firebase-tools, proyecto demo-qsym, 127.0.0.1). Trabaja en una copia
# temporal del árbol: no escribe en el repositorio. Nunca lo invoca la CI ni el workflow.
# Requiere: bash, python3, jq, perl, lsof, node/npx y Java (emulador). Duración: unos 12 minutos.
set -uo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
stubs="$root/scripts/ci/i20/dryrun/bin"
work="$(mktemp -d)"
blocker=""
# DRYRUN_KEEP=<dir>: conserva la salida de cada escenario (<nombre>.out) como evidencia.
cleanup() {
  [[ -n "$blocker" ]] && kill "$blocker" 2>/dev/null
  [[ -n "${DRYRUN_KEEP:-}" ]] && { mkdir -p "$DRYRUN_KEEP"; cp "$work"/*.out "$DRYRUN_KEEP"/ 2>/dev/null; }
  rm -rf "$work"
}
trap cleanup EXIT
(cd "$root" && tar --exclude=./.git --exclude=./build -cf - .) | tar -xf - -C "$work"
(cd "$work" && git init -q && git add -A && git -c user.name=dryrun -c user.email=dryrun@localhost commit -qm dryrun)
printf 'QSYM_I20_JOB=2\nQSYM_I20_MECHANISM=m2\n' > "$work/job2.conf"
printf 'QSYM_I20_JOB=2\nQSYM_I20_MECHANISM=auto\n' > "$work/job2-auto.conf"

pass=0 fail=0
results=()
# scenario <nombre> <rc esperado> <conf|-> <comprobaciones separadas por ;> [VAR=valor…]
# Comprobación: «+texto» debe aparecer en la salida; «-texto» no debe aparecer; «!upload» exige que
# no exista directorio publicable; «=upload» exige que exista.
scenario() {
  local name="$1" want="$2" conf="$3" checks="$4" got ok=1 check text
  shift 4
  if [[ -n "${selected:-}" && " ${selected} " != *" ${name} "* ]]; then return; fi
  rm -rf "$work/build/ci/i20"
  local envs=(PATH="$stubs:$PATH")
  [[ "$conf" != - ]] && envs+=(QSYM_I20_CONF="$work/$conf")
  (cd "$work" && env "${envs[@]}" "$@" timeout 1200 scripts/ci/i20/run-experiment.sh DRYRUN-UDID > "$work/$name.out" 2>&1)
  got=$?
  [[ "$got" == "$want" ]] || ok=0
  IFS=';' read -r -a list <<< "$checks"
  for check in "${list[@]}"; do
    [[ -z "$check" ]] && continue
    text="${check:1}"
    case "$check" in
      +*) grep -qF -- "$text" "$work/$name.out" || { ok=0; echo "  ${name}: falta «${text}»"; } ;;
      -*) if grep -qF -- "$text" "$work/$name.out"; then ok=0; echo "  ${name}: aparece «${text}»"; fi ;;
      '!upload') if compgen -G "$work/build/ci/i20/*/upload" >/dev/null; then ok=0; echo "  ${name}: hay directorio publicable"; fi ;;
      '=upload') compgen -G "$work/build/ci/i20/*/upload" >/dev/null || { ok=0; echo "  ${name}: falta directorio publicable"; } ;;
    esac
  done
  if [[ $ok -eq 1 ]]; then pass=$((pass + 1)); results+=("ok   ${name} (rc=${got})")
  else fail=$((fail + 1)); results+=("FAIL ${name} (rc=${got}, esperado ${want})"); tail -25 "$work/$name.out" | sed 's/^/     /'; fi
  echo "${results[${#results[@]}-1]}"
}
selected="${*:-}"
JWT_PREFIX="eyJhbGciOiJub25l"

# Referencia: ejecuciones válidas.
scenario job1-valido 0 - "+completo y válido;+Experimento VÁLIDO;+mecanismo efectivo para C4: m1;=upload"
scenario job2-m2-valido 0 job2.conf "+completo y válido;+exigido 1–4 con M2;=upload"
scenario job2-auto-rechazado 1 job2-auto.conf "+auto solo en el job 1"

# OBS-A2L-01 · medición ausente: sin eventos I20J la repetición no es válida (antes, pico 0 ≤ 4 pasaba).
scenario obs01-sin-traza 1 job2.conf "+medición no utilizable;+sin eventos I20J;+Experimento NO VÁLIDO" STUB_NO_TRACE=1

# OBS-A2L-02 · registros sin revisar: ni el error de compilación ni las pruebas filtran un JWT sin firma.
scenario obs02-compilacion 1 job2.conf "-${JWT_PREFIX};+retenido;+INCOMPLETO O NO VÁLIDO" STUB_BUILD_FAIL=1
scenario obs02-fuga-pruebas 1 job2.conf "-${JWT_PREFIX};+HALLAZGO · jwt;!upload" STUB_LEAK=1
# K3-013 · la salida del verificador no llega al registro del job antes de privacy-scan.
scenario obs02-verificador 1 job2.conf "-${JWT_PREFIX};+HALLAZGO · jwt;!upload" STUB_VERIFY_LEAK=1

# OBS-A2L-03 · aislamiento, control estricto y fallos de los brazos como datos.
scenario obs03-llavero 1 job2.conf "+aislamiento del simulador NO conforme;+INCOMPLETO O NO VÁLIDO" STUB_KEYCHAIN_FAIL=1
scenario obs03-control-sin-1d 1 - "+evidencia obligatoria encontrada 0 veces;+integridad 308: veredicto con estado 20" STUB_UI_NO_1D=1
scenario obs03-control-con-fallo 1 - "+integridad 308: veredicto con estado 10" STUB_UI_FAIL=1
scenario obs03-brazos-con-fallos 0 job2.conf "+conforme_con_fallos;+completo y válido" STUB_REP_FAIL=2
python3 -m http.server 9099 --bind 127.0.0.1 >/dev/null 2>&1 &
blocker=$!
sleep 1
scenario obs03-puerto-ocupado 1 job2.conf "+rc=31;+INCOMPLETO O NO VÁLIDO"
kill "$blocker" 2>/dev/null; wait "$blocker" 2>/dev/null; blocker=""

# OBS-A2L-04 · sondas con limpieza no confirmada invalidan el job.
scenario obs04-limpieza 1 - "+P-AUTH: limpieza no confirmada;+INCOMPLETO O NO VÁLIDO" STUB_PROBE_CLEANUP=0
# K3-013 · sesión abierta tras el drenaje y app aún registrada al final, aunque el evento diga «confirmed».
scenario obs04-sesion-tras-drenaje 1 - "+P-AUTH: estado final sessions_open=1;+INCOMPLETO O NO VÁLIDO" STUB_PROBE_FINAL=sessions_open
scenario obs04-estado-final 1 - "+P-AUTH: estado final apps_remaining=1;+INCOMPLETO O NO VÁLIDO" STUB_PROBE_FINAL=apps_remaining

echo
printf '%s\n' "${results[@]}"
echo "dryrun: ${pass} correctos, ${fail} fallidos"
[[ $fail -eq 0 ]]
