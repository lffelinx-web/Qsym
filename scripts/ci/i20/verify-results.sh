#!/usr/bin/env bash
# I-20 · Verificador estricto de recuentos, fallos y pruebas omitidas (K3-011, condición 6).
#
# Falla ante un resumen inexistente, inválido o incompleto, al contrario que summarize-tests.sh:
# no hay valores por defecto. Comprueba también fallos, omisiones y resultados esperados.
#
# Uso:
#   verify-results.sh --label L --expected-total N
#                     (--xcresult RUTA | --summary-json RUTA | --log-only)
#                     [--log RUTA] [--expected-swift-tests N] [--expected-swift-suites N]
#                     [--expected-known-issues N] [--out VEREDICTO.json]
#                     [--require-line REGEX]…   (cada expresión debe aparecer EXACTAMENTE una vez en el
#                                                registro; p. ej. las fases 1d y 2 de test01a)
#
# Salida:
#   0  conforme: recuentos exactos, 0 omitidas, 0 fallos.
#   10 recuentos conformes y 0 omitidas, pero con fallos (resultado de la prueba, no de integridad).
#   20 NO CONFORME (integridad): resumen ausente/ilegible/incompleto, total distinto del esperado,
#      omitidas ≠ 0, incoherencias internas, o el registro contradice el resumen.
#   2  uso incorrecto.
# Compatible con bash 3.2 (macOS). Requiere jq.
set -uo pipefail

label="" expected_total="" xcresult="" summary_json="" log_only=0 log="" out=""
expected_swift_tests="" expected_swift_suites="" expected_known=0
required=()

usage() { sed -n '2,20p' "$0" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --label) label="${2:-}"; shift 2 ;;
    --expected-total) expected_total="${2:-}"; shift 2 ;;
    --xcresult) xcresult="${2:-}"; shift 2 ;;
    --summary-json) summary_json="${2:-}"; shift 2 ;;
    --log-only) log_only=1; shift ;;
    --log) log="${2:-}"; shift 2 ;;
    --expected-swift-tests) expected_swift_tests="${2:-}"; shift 2 ;;
    --expected-swift-suites) expected_swift_suites="${2:-}"; shift 2 ;;
    --expected-known-issues) expected_known="${2:-}"; shift 2 ;;
    --out) out="${2:-}"; shift 2 ;;
    --require-line) [[ -n "${2:-}" ]] || usage; required+=("$2"); shift 2 ;;
    *) usage ;;
  esac
done
is_int() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }
[[ -n "$label" ]] || usage
sources=0
[[ -n "$xcresult" ]] && sources=$((sources + 1))
[[ -n "$summary_json" ]] && sources=$((sources + 1))
[[ $log_only -eq 1 ]] && sources=$((sources + 1))
[[ $sources -eq 1 ]] || usage
[[ $log_only -eq 0 ]] && { is_int "$expected_total" || usage; }
[[ $log_only -eq 1 && -z "$log" ]] && usage
is_int "$expected_known" || usage

problems=()   # integridad
failures=()   # resultado
note() { echo "verify[${label}]: $*"; }
bad() { problems+=("$1"); note "NO CONFORME · $1"; }

command -v jq >/dev/null 2>&1 || { bad "jq no disponible"; }

total="" passed="" failed="" skipped="" known="" result=""
# 1. Resumen del .xcresult (salvo en modo --log-only).
if [[ $log_only -eq 0 ]]; then
  tmp_json=""
  if [[ -n "$xcresult" ]]; then
    if [[ ! -d "$xcresult" ]]; then
      bad "no existe el .xcresult (${xcresult})"
    else
      tmp_json="$(mktemp)"
      if ! xcrun xcresulttool get test-results summary --path "$xcresult" > "$tmp_json" 2>/dev/null; then
        bad "xcresulttool no pudo leer el resumen"
      fi
      summary_json="$tmp_json"
    fi
  fi
  if [[ -n "$summary_json" && ${#problems[@]} -eq 0 ]]; then
    if [[ ! -s "$summary_json" ]]; then
      bad "resumen vacío o inexistente"
    elif ! jq -e 'type == "object"' "$summary_json" >/dev/null 2>&1; then
      bad "resumen inválido (no es un objeto JSON)"
    else
      for key in totalTestCount passedTests failedTests skippedTests expectedFailures; do
        if ! jq -e --arg k "$key" 'has($k) and (.[$k] | type == "number") and (.[$k] == (.[$k] | floor)) and (.[$k] >= 0)' \
             "$summary_json" >/dev/null 2>&1; then
          bad "campo ausente o no entero: ${key}"
        fi
      done
      if ! jq -e 'has("result") and (.result | type == "string")' "$summary_json" >/dev/null 2>&1; then
        bad "campo ausente o no textual: result"
      fi
      if [[ ${#problems[@]} -eq 0 ]]; then
        total=$(jq -r '.totalTestCount' "$summary_json"); passed=$(jq -r '.passedTests' "$summary_json")
        failed=$(jq -r '.failedTests' "$summary_json"); skipped=$(jq -r '.skippedTests' "$summary_json")
        known=$(jq -r '.expectedFailures' "$summary_json"); result=$(jq -r '.result' "$summary_json")
        [[ "$total" == "$expected_total" ]] || bad "total ${total}, esperado ${expected_total}"
        [[ "$skipped" == 0 ]] || bad "omitidas ${skipped} (exigido 0)"
        [[ "$known" == "$expected_known" ]] || bad "fallos esperados (known issues) ${known}, esperado ${expected_known}"
        [[ $((passed + failed + skipped + known)) -eq $total ]] || bad "incoherencia: aprobadas+fallidas+omitidas+esperadas ≠ total"
        case "$result" in
          Passed) [[ "$failed" == 0 ]] || bad "incoherencia: result=Passed con ${failed} fallidas" ;;
          Failed) [[ "$failed" != 0 ]] || bad "incoherencia: result=Failed sin pruebas fallidas" ;;
          *) bad "result desconocido: ${result}" ;;
        esac
        if [[ "$failed" != 0 ]]; then
          if ! jq -e '(.testFailures | type == "array") and (.testFailures | length > 0)' "$summary_json" >/dev/null 2>&1; then
            bad "hay ${failed} fallidas pero testFailures está ausente o vacío (resumen incompleto)"
          fi
          failures+=("${failed} pruebas fallidas (xcresult)")
        fi
      fi
    fi
  fi
  [[ -n "$tmp_json" ]] && rm -f "$tmp_json"
fi

# 2. Registro: recuento de Swift Testing, omitidas y relanzamientos de xcodebuild.
log_tests="" log_suites="" log_status="" log_skipped="" log_restarts=""
if [[ -n "$log" ]]; then
  if [[ ! -s "$log" ]]; then
    bad "registro vacío o inexistente (${log})"
  else
    # Una línea final por proceso de Swift Testing: «Test run with N tests in M suites passed|failed».
    runs=$(grep -aoE 'Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed)' "$log" || true)
    if [[ -z "$runs" ]]; then
      [[ -n "$expected_swift_tests" ]] && bad "el registro no contiene ninguna línea «Test run with …»"
    else
      log_tests=$(printf '%s\n' "$runs" | awk '{s += $4} END {print s + 0}')
      log_suites=$(printf '%s\n' "$runs" | awk '{s += $7} END {print s + 0}')
      if printf '%s\n' "$runs" | grep -q ' failed$'; then log_status=failed; else log_status=passed; fi
    fi
    log_skipped=$(grep -acE '(➜|↳).* skipped' "$log" || true)
    log_restarts=$(grep -acF 'Restarting after unexpected exit' "$log" || true)
    [[ "${log_skipped:-0}" == 0 ]] || bad "el registro muestra ${log_skipped} pruebas o suites omitidas"
    [[ "${log_restarts:-0}" == 0 ]] || bad "xcodebuild relanzó el proceso de pruebas ${log_restarts} veces (ejecución no limpia)"
    if [[ -n "$expected_swift_tests" ]]; then
      [[ "${log_tests:-}" == "$expected_swift_tests" ]] || bad "Swift Testing ejecutó ${log_tests:-?} pruebas según el registro, esperado ${expected_swift_tests}"
    fi
    if [[ -n "$expected_swift_suites" ]]; then
      [[ "${log_suites:-}" == "$expected_swift_suites" ]] || bad "Swift Testing ejecutó ${log_suites:-?} suites según el registro, esperado ${expected_swift_suites}"
    fi
    if [[ "${log_status:-}" == failed ]]; then failures+=("Swift Testing informa de fallos en el registro"); fi
    for pattern in ${required[@]+"${required[@]}"}; do
      hits=$(grep -acE -e "$pattern" -- "$log" || true)
      [[ "${hits:-0}" == 1 ]] || bad "evidencia obligatoria encontrada ${hits:-0} veces (exigida 1): ${pattern}"
    done
    if [[ $log_only -eq 0 && -n "$failed" && "$failed" == 0 && "${log_status:-}" == failed ]]; then
      bad "el registro informa de fallos y el resumen no"
    fi
  fi
elif [[ $log_only -eq 1 ]]; then
  bad "modo --log-only sin registro"
elif [[ ${#required[@]} -gt 0 ]]; then
  bad "se exige evidencia en el registro pero no se indicó --log"
fi

status=0
if [[ ${#problems[@]} -gt 0 ]]; then
  status=20
elif [[ ${#failures[@]} -gt 0 ]]; then
  status=10
fi
case "$status" in 0) verdict=conforme ;; 10) verdict=conforme_con_fallos ;; *) verdict=no_conforme ;; esac
note "veredicto=${verdict} total=${total:-?}/${expected_total:-?} aprobadas=${passed:-?} fallidas=${failed:-?} omitidas=${skipped:-?} esperadas=${known:-?} · registro: pruebas=${log_tests:-?} suites=${log_suites:-?} omitidas=${log_skipped:-?} relanzamientos=${log_restarts:-?}"

if [[ -n "$out" ]] && command -v jq >/dev/null 2>&1; then
  printf '%s\n' ${problems[@]+"${problems[@]}"} | jq -R . | jq -s . > "${out}.problems" 2>/dev/null || echo '[]' > "${out}.problems"
  jq -n --arg label "$label" --arg verdict "$verdict" --argjson status "$status" \
    --arg total "${total:-}" --arg expected "${expected_total:-}" --arg passed "${passed:-}" --arg failed "${failed:-}" \
    --arg skipped "${skipped:-}" --arg known "${known:-}" --arg result "${result:-}" \
    --arg log_tests "${log_tests:-}" --arg log_suites "${log_suites:-}" --arg log_skipped "${log_skipped:-}" \
    --arg log_restarts "${log_restarts:-}" --slurpfile problems "${out}.problems" \
    '{label: $label, verdict: $verdict, status: $status, total: $total, expected_total: $expected, passed: $passed,
      failed: $failed, skipped: $skipped, known_issues: $known, result: $result,
      log: {swift_tests: $log_tests, swift_suites: $log_suites, skipped_lines: $log_skipped, restarts: $log_restarts},
      problems: $problems[0]}' > "$out"
  rm -f "${out}.problems"
fi
exit "$status"
