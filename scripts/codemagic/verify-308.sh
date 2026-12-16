#!/bin/bash
# CM-004 · Verificador estricto de las 308 pruebas (criterios de K1-RERUN-001). Compatible con Bash 3.2.
# Uso: verify-308.sh [directorio con test-summary.json, test-cases.json y test.log]   (por defecto build/ci)
# A diferencia de summarize-tests.sh, no tiene valores por defecto: un dato ausente es un fallo.
# Comprueba criterios; no emite el veredicto, que corresponde a run-tests.sh tras conservar el resultado original.
# Salida: 0 criterios cumplidos · 10 criterios incumplidos (las pruebas o su ejecución)
#         20 sin evidencia (archivos ausentes, ilegibles o incompletos)
set -uo pipefail
dir="${1:-build/ci}"
summary="$dir/test-summary.json"; cases="$dir/test-cases.json"; log="$dir/test.log"
manifest="$(cd "$(dirname "$0")" && pwd)/pruebas-308.jsonl"
problems=0; missing=0
ok()  { echo "OK     $1"; }
bad() { echo "FALLO  $1"; problems=$((problems+1)); }
gone() { echo "FALTA  $1"; missing=$((missing+1)); }
finish() {
  if [[ $missing -gt 0 ]]; then echo "criterios=SIN EVIDENCIA"; exit 20; fi
  if [[ $problems -gt 0 ]]; then echo "criterios=INCUMPLIDOS (${problems})"; exit 10; fi
  echo "criterios=CUMPLIDOS"; exit 0
}
command -v jq >/dev/null 2>&1 || gone "jq"
for f in "$summary" "$cases"; do
  { [[ -s "$f" ]] && jq -e 'type == "object"' "$f" >/dev/null 2>&1; } || gone "${f##*/} ausente o ilegible"
done
[[ -s "$log" ]] || gone "test.log ausente o vacío"
[[ -s "$manifest" ]] || gone "pruebas-308.jsonl ausente o vacío"
[[ $missing -eq 0 ]] || finish

eq() { if [[ "$2" == "$3" ]]; then ok "$1: $2"; else bad "$1: ${2:-ausente}; se exige $3"; fi; }
s() { jq -r "$1 | if . == null then \"ausente\" else tostring end" "$summary" 2>/dev/null; }
n() { LC_ALL=C grep -acF -- "$1" "$log"; }   # líneas del registro que contienen el texto literal

# 1. Resumen del .xcresult.
eq "Resultado" "$(s .result)" Passed
eq "Pruebas" "$(s .totalTestCount)" 308
eq "Aprobadas" "$(s .passedTests)" 308
eq "Fallidas" "$(s .failedTests)" 0
eq "Omitidas" "$(s .skippedTests)" 0
eq "Fallos esperados" "$(s .expectedFailures)" 0
eq "Dispositivo" "$(s '[.devicesAndConfigurations[]?.device | "\(.deviceName) · iOS \(.osVersion)"] | join(", ")')" "iPhone 17 Pro · iOS 26.5"

# 2. Composición: 235 de paquetes (12+30+37+111+6+39), 65 de integración y 8 de interfaz.
want="QSymCoreTests 12/12
QSymDesignSystemTests 6/6
QSymFeaturesTests 39/39
QSymIdentityTests 30/30
QSymInfrastructureTests 111/111
QSymIntegrationTests 65/65
QSymMessagingTests 37/37
QSymUITests 8/8"
got=$(jq -r '[.testNodes[]? | recurse(.children[]?) | select(.nodeType | test("bundle$")) |
  {name, c: [recurse(.children[]?) | select(.nodeType == "Test Case") | .result]}] | sort_by(.name)[] |
  "\(.name) \([.c[] | select(. == "Passed")] | length)/\(.c | length)"' "$cases" 2>/dev/null | tr -d '\r')
if [[ "$got" == "$want" ]]; then ok "Composición: 235 de paquetes, 65 de integración y 8 de interfaz, todas aprobadas"
else bad "Composición distinta (aprobadas/total):"; sed 's/^/         /' <<< "$got"; fi

# 3. Identidad: exactamente las 308 pruebas de pruebas-308.jsonl (paquete, identificador completo y argumentos).
#    Una prueba parametrizada es UN caso; sus argumentos se comparan aparte, también los repetidos.
found=$(jq -a -c '[.testNodes[]? | recurse(.children[]?) | select(.nodeType | test("bundle$")) | .name as $b
  | recurse(.children[]?) | select(.nodeType == "Test Case")
  | [$b, .nodeIdentifier, ([.children[]? | select(.nodeType == "Arguments") | .name] | sort)]] | sort | .[]' "$cases" 2>/dev/null | tr -d '\r')
if [[ "$(jq -s '[.[] | .[0:2]] | unique | length' "$manifest" 2>/dev/null | tr -d '\r')" != 308 ]]; then bad "La lista de referencia no contiene 308 pruebas distintas"
elif [[ "$found" == "$(jq -a -c . "$manifest" | tr -d '\r')" ]]; then ok "Identidad: las 308 pruebas previstas, sin repetidas, ausentes ni ajenas, con sus argumentos"
else
  bad "Identidad: la lista de pruebas no es la prevista (< falta o difiere · > sobra o difiere)"
  diff "$manifest" <(printf '%s\n' "$found") | grep '^[<>]' | cut -c1-200 | head -20 | sed 's/^/         /'
fi
eq "Argumentos aprobados" "$(jq -r '[.testNodes[]? | recurse(.children[]?) | select(.nodeType == "Arguments") | .result] | "\([.[] | select(. == "Passed")] | length)/\(length)"' "$cases" 2>/dev/null | tr -d '\r')" 97/97

# 4. Ejecutor: un solo proceso, sin reinicios, arranques agotados ni fallos tolerados.
eq "Reinicios del ejecutor" "$(n 'Restarting after unexpected exit, crash, or test timeout')" 0
eq "Fallos tolerados por XCTExpectFailure" "$(n 'XCTExpectFailure: matcher accepted')" 0
eq "Arranques con incidencia" "$(n 'EVIDENCIA XCUITest: arranque con incidencia')" 0
eq "Primeras consultas largas o agotadas" "$(n 'EVIDENCIA XCUITest: primera consulta tras el arranque larga o agotada')" 0
eq "Cierre correcto de xcodebuild" "$(n '** TEST SUCCEEDED **')" 1
eq "Cierre fallido de xcodebuild" "$(n '** TEST FAILED **')" 0

# 5. Secuencia de interfaz. Se extraen del registro, en su orden, los inicios y finales de las 8 pruebas, las
#    fases de test01a y su relanzamiento, y se exige la secuencia exacta: cada evidencia debe estar entre el
#    inicio y el final de test01a. «passed» no basta (incidencia I-19), ni que las evidencias existan.
sequence="test00:started test00:passed
test01a:started fase:1a fase:1b fase:1c fase:1d relanzamiento fase:2 test01a:passed
test01b:started test01b:passed test01c:started test01c:passed test01d:started test01d:passed
test01e:started test01e:passed test02:started test02:passed test03:started test03:passed"
sequence=$(tr '\n' ' ' <<< "$sequence"); sequence="${sequence% }"
events=$(LC_ALL=C sed -nE \
  -e "s/.*Test Case '-\[QSymUITests\.QSymUITests (test[0-9]+[a-z]*)_[A-Za-z0-9_]*\]' ([a-z]+).*/\1:\2/p" \
  -e 's/.*EVIDENCIA test01a tiempos · ([^ ]+).*/fase:\1/p' \
  -e 's/.*EVIDENCIA relanzamiento:.*/relanzamiento/p' "$log" | tr -d '\r' | tr '\n' ' ')
events="${events% }"
if [[ "$events" == "$sequence" ]]; then ok "Secuencia de interfaz: 8 pruebas en orden; test01a con 1a, 1b, 1c, 1d, relanzamiento y 2 dentro de su ejecución"
else bad "Secuencia de interfaz distinta de la exigida:"; echo "         ${events:-ninguna}"; fi
relaunch=$(LC_ALL=C sed -nE 's/.*EVIDENCIA relanzamiento: .*asociaciones totales ([0-9]+) → ([0-9]+).*/\1 \2/p' "$log" | tr -d '\r')
if [[ "$relaunch" =~ ^([0-9]+)\ ([0-9]+)$ && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[2]}" ]]; then
  ok "Relanzamiento de test01a: misma identidad, ${BASH_REMATCH[1]} asociaciones antes y después"
else bad "Relanzamiento de test01a: falta su evidencia o cambia el número de asociaciones"; fi

# 6. Datos informativos: no deciden el veredicto.
echo "INFO   reintento propio del diagnóstico (test00): $(n 'EVIDENCIA diagnóstico: primera sonda sin respuesta')"
jq -r '.testFailures[]? | "INFO   fallo en \(.targetName) · \(.testName)"' "$summary" 2>/dev/null | tr -d '\r'
finish
