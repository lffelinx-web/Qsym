#!/usr/bin/env bash
# I-20 · Autopruebas de verify-results.sh y privacy-scan.sh con datos sintéticos (Ubuntu o macOS).
# No usa xcresulttool ni simuladores: valida la lógica de decisión mediante --summary-json y --log-only.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0 fail=0

expect() { # expect NOMBRE CÓDIGO_ESPERADO comando…
  local name="$1" want="$2"; shift 2
  "$@" >"$tmp/out.txt" 2>&1; local got=$?
  if [[ $got -eq $want ]]; then pass=$((pass + 1)); echo "ok   ${name} (rc=${got})"
  else fail=$((fail + 1)); echo "FAIL ${name}: rc=${got}, esperado ${want}"; sed 's/^/     /' "$tmp/out.txt"; fi
}
summary() { # summary FICHERO total aprobadas fallidas omitidas esperadas result [con_detalle]
  local failures='[]'
  [[ "${8:-}" == 1 ]] && failures='[{"testName":"t()","failureText":"x"}]'
  printf '{"result":"%s","totalTestCount":%s,"passedTests":%s,"failedTests":%s,"skippedTests":%s,"expectedFailures":%s,"testFailures":%s}\n' \
    "$7" "$2" "$3" "$4" "$5" "$6" "$failures" > "$1"
}
V="$here/verify-results.sh"
log_ok="$tmp/ok.log"
printf '%s\n' '✔ Test run with 65 tests in 12 suites passed after 120.0 seconds.' > "$log_ok"
log_skip="$tmp/skip.log"
printf '%s\n' '➜ Test example() skipped: "x"' '✔ Test run with 65 tests in 12 suites passed after 1 seconds.' > "$log_skip"
log_fail="$tmp/fail.log"
printf '%s\n' '✘ Test run with 65 tests in 12 suites failed after 1 seconds with 4 issues.' > "$log_fail"
log_restart="$tmp/restart.log"
printf '%s\n' 'Restarting after unexpected exit, crash, or test timeout in X' '✔ Test run with 65 tests in 12 suites passed after 1 seconds.' > "$log_restart"
log_split="$tmp/split.log"
printf '%s\n' '✔ Test run with 12 tests in 3 suites passed after 1 seconds.' '✔ Test run with 53 tests in 9 suites passed after 1 seconds.' > "$log_split"

summary "$tmp/s-ok.json" 65 65 0 0 0 Passed
expect "resumen conforme" 0 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_ok" --expected-swift-tests 65 --expected-swift-suites 12
expect "registro dividido en varios procesos suma bien" 0 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_split" --expected-swift-tests 65 --expected-swift-suites 12
expect "resumen inexistente" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/no-existe.json"
: > "$tmp/s-empty.json"
expect "resumen vacío" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-empty.json"
printf '{"result": "Passed", "totalTestCount": 65,' > "$tmp/s-trunc.json"
expect "resumen truncado (JSON inválido)" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-trunc.json"
printf '[]\n' > "$tmp/s-array.json"
expect "resumen que no es objeto" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-array.json"
printf '{"result":"Passed","totalTestCount":65,"passedTests":65,"failedTests":0,"expectedFailures":0}\n' > "$tmp/s-noskip.json"
expect "falta skippedTests" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-noskip.json"
printf '{"totalTestCount":65,"passedTests":65,"failedTests":0,"skippedTests":0,"expectedFailures":0}\n' > "$tmp/s-noresult.json"
expect "falta result" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-noresult.json"
printf '{"result":"Passed","totalTestCount":"65","passedTests":65,"failedTests":0,"skippedTests":0,"expectedFailures":0}\n' > "$tmp/s-str.json"
expect "total no entero (cadena)" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-str.json"
printf '{"result":"Passed","totalTestCount":65.5,"passedTests":65,"failedTests":0,"skippedTests":0,"expectedFailures":0}\n' > "$tmp/s-frac.json"
expect "total fraccionario" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-frac.json"
printf '{"result":"Passed","totalTestCount":65,"passedTests":65,"failedTests":0,"skippedTests":null,"expectedFailures":0}\n' > "$tmp/s-null.json"
expect "omitidas null" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-null.json"
summary "$tmp/s-skip.json" 65 64 0 1 0 Passed
expect "una prueba omitida" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-skip.json"
summary "$tmp/s-total.json" 64 64 0 0 0 Passed
expect "total distinto del esperado" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-total.json"
summary "$tmp/s-zero.json" 0 0 0 0 0 Passed
expect "cero pruebas ejecutadas" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-zero.json"
summary "$tmp/s-incoh.json" 65 60 0 0 0 Passed
expect "suma incoherente" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-incoh.json"
summary "$tmp/s-known.json" 65 64 0 0 1 Passed
expect "fallo esperado no previsto" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-known.json"
expect "fallo esperado previsto" 0 "$V" --label t --expected-total 65 --summary-json "$tmp/s-known.json" --expected-known-issues 1
summary "$tmp/s-fail.json" 65 61 4 0 0 Failed 1
expect "fallos con integridad conforme" 10 "$V" --label t --expected-total 65 --summary-json "$tmp/s-fail.json" --log "$log_fail" --expected-swift-tests 65
summary "$tmp/s-fail-nodetail.json" 65 61 4 0 0 Failed
expect "fallos sin detalle (incompleto)" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-fail-nodetail.json"
summary "$tmp/s-passed-fail.json" 65 61 4 0 0 Passed 1
expect "result=Passed con fallidas" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-passed-fail.json"
summary "$tmp/s-weird.json" 65 65 0 0 0 Unknown
expect "result desconocido" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-weird.json"
expect "registro con omisión" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_skip"
expect "registro con relanzamiento" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_restart"
expect "registro con fallos y resumen sin fallos" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_fail"
expect "registro con otro recuento" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_ok" --expected-swift-tests 64
expect "registro inexistente" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$tmp/no.log"
printf 'nada\n' > "$tmp/empty-run.log"
expect "registro sin línea de cierre" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$tmp/empty-run.log" --expected-swift-tests 65
expect "solo registro conforme" 0 "$V" --label t --log-only --log "$log_ok" --expected-swift-tests 65
expect "xcresult inexistente" 20 "$V" --label t --expected-total 65 --xcresult "$tmp/no.xcresult"
expect "uso: sin fuente" 2 "$V" --label t --expected-total 65
expect "uso: total no numérico" 2 "$V" --label t --expected-total x --summary-json "$tmp/s-ok.json"
expect "uso: dos fuentes" 2 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log-only --log "$log_ok"
"$V" --label t --expected-total 65 --summary-json "$tmp/s-skip.json" --out "$tmp/v.json" >/dev/null 2>&1
expect "veredicto JSON escrito y válido" 0 jq -e '.verdict == "no_conforme" and .status == 20 and (.problems | length) >= 1' "$tmp/v.json"

# OBS-A2L-03 · evidencias obligatorias del control (fases 1d y 2 de test01a), exactamente una vez.
log_ui="$tmp/ui.log"
printf '%s\n' '✔ Test run with 65 tests in 12 suites passed after 1 seconds.' \
  'EVIDENCIA test01a tiempos · 1d código QR y verificación administrativa: 3946 ms (acumulado 1 ms)' \
  'EVIDENCIA test01a tiempos · 2 cierre y relanzamiento con restauración: 22295 ms (acumulado 1 ms)' > "$log_ui"
grep -v ' · 2 cierre' "$log_ui" > "$tmp/ui-no2.log"
cat "$log_ui" "$log_ui" > "$tmp/ui-dup.log"
R1d='EVIDENCIA test01a tiempos · 1d código QR y verificación administrativa: [0-9]+ ms'
R2='EVIDENCIA test01a tiempos · 2 cierre y relanzamiento con restauración: [0-9]+ ms'
expect "OBS-03 control con fases 1d y 2" 0 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$log_ui" --require-line "$R1d" --require-line "$R2"
expect "OBS-03 control sin la fase 2" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$tmp/ui-no2.log" --require-line "$R1d" --require-line "$R2"
expect "OBS-03 control con evidencia duplicada" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --log "$tmp/ui-dup.log" --require-line "$R1d"
expect "OBS-03 evidencia exigida sin registro" 20 "$V" --label t --expected-total 65 --summary-json "$tmp/s-ok.json" --require-line "$R1d"
expect "OBS-03 control con fallos no es conforme" 10 "$V" --label t --expected-total 65 --summary-json "$tmp/s-fail.json" --log "$log_fail"

# privacy-scan.sh
P="$here/privacy-scan.sh"
mkdir -p "$tmp/clean" "$tmp/dirty1" "$tmp/dirty2" "$tmp/dirty3" "$tmp/dirty4" "$tmp/dirty5" "$tmp/dirty6"
printf 'I20J {"kind":"measure","label":"createIdentity.total","ms":4120}\n' > "$tmp/clean/a.log"
expect "privacidad: limpio" 0 "$P" "$tmp/clean"
# Los secretos de prueba se ensamblan en tiempo de ejecución para que este fichero no los contenga literalmente.
printf 'token=eyJ%s.eyJ%s.%s\n' 'hbGciOiJIUzI1NiJ9abc' 'zdWIiOiIxMjMifQabc' 'c2lnbmF0dXJl' > "$tmp/dirty1/a.log"
expect "privacidad: JWT" 1 "$P" "$tmp/dirty1"
printf 'Authorization: %s abcdef0123456789\n' 'Bearer' > "$tmp/dirty2/a.log"
expect "privacidad: cabecera Bearer" 1 "$P" "$tmp/dirty2"
printf 'key=%s%s\n' 'AIza' 'SyA1234567890abcdefghijklmnopqrstuv' > "$tmp/dirty3/a.log"
expect "privacidad: clave de API" 1 "$P" "$tmp/dirty3"
printf '%s%s\n' 'ghp_' 'abcdefghijklmnopqrstuvwxyz0123456789' > "$tmp/dirty4/a.txt"
expect "privacidad: token de GitHub" 1 "$P" "$tmp/dirty4"
printf -- '-----BEGIN %s-----\n' 'PRIVATE KEY' > "$tmp/dirty5/a.txt"
expect "privacidad: clave privada" 1 "$P" "$tmp/dirty5"
printf 'x' > "$tmp/dirty6/a.xcresult"
expect "privacidad: binario o tipo no permitido" 1 "$P" "$tmp/dirty6"
mkdir -p "$tmp/asset" "$tmp/mail"
printf 'CompileAsset AppIcon60x60@2x.png\n' > "$tmp/asset/a.log"
expect "privacidad: recurso @2x no es correo" 0 "$P" "$tmp/asset"
printf 'contacto %s@%s\n' 'alguien' 'example.org' > "$tmp/mail/a.log"
expect "privacidad: dirección de correo" 1 "$P" "$tmp/mail"
# OBS-A2L-02 · JWT sin firma (alg none, como los del emulador), con y sin punto final, y cabeceras
# con espacio o salto de línea. Se ensamblan en tiempo de ejecución.
h_none="$(printf '%s' '{"alg":"none","typ":"JWT"}' | base64 | tr '+/' '-_' | tr -d '=\n')"
h_space="$(printf '%s' '{ "alg":"none"}' | base64 | tr '+/' '-_' | tr -d '=\n')"
h_nl="$(printf '{\n"alg":"none"}' | base64 | tr '+/' '-_' | tr -d '=\n')"
payload="$(printf '%s' '{"sub":"x","aud":"demo-qsym"}' | base64 | tr '+/' '-_' | tr -d '=\n')"
n=0
for token in "${h_none}.${payload}." "${h_none}.${payload}" "${h_space}.${payload}." "${h_nl}.${payload}." "idToken=${h_none}.${payload}."; do
  n=$((n + 1)); mkdir -p "$tmp/unsigned$n"
  printf 'respuesta %s\n' "$token" > "$tmp/unsigned$n/a.log"
  expect "OBS-02 privacidad: JWT sin firma, variante ${n}" 1 "$P" "$tmp/unsigned$n"
done
mkdir -p "$tmp/words"
printf 'Compiling keyAgreement.swift monkeyAudit.value\n' > "$tmp/words/a.log"
expect "OBS-02 privacidad: palabras con eyA/ewo no son JWT" 0 "$P" "$tmp/words"
expect "privacidad: directorio inexistente" 2 "$P" "$tmp/no-existe"

echo "autopruebas: ${pass} correctas, ${fail} fallidas"
[[ $fail -eq 0 ]]
