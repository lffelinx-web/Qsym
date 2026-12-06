#!/usr/bin/env bash
# Resume el .xcresult de pruebas en el resumen del job y en JSON.
set -uo pipefail

bundle="build/ci/Test.xcresult"
summary_file="${GITHUB_STEP_SUMMARY:-/dev/stdout}"

if [[ ! -d "$bundle" ]]; then
  echo "### Pruebas" >> "$summary_file"
  echo "No se generó $bundle (la compilación o las pruebas no llegaron a ejecutarse)." >> "$summary_file"
  exit 0
fi

xcrun xcresulttool get test-results summary --path "$bundle" > build/ci/test-summary.json || true
xcrun xcresulttool get test-results tests --path "$bundle" > build/ci/test-cases.json || true

{
  echo "### Pruebas"
  jq -r '"| Resultado | Total | Aprobadas | Fallidas | Omitidas |",
         "| --- | --- | --- | --- | --- |",
         "| \(.result) | \(.totalTestCount) | \(.passedTests) | \(.failedTests) | \(.skippedTests) |"' \
    build/ci/test-summary.json 2>/dev/null || echo "No se pudo leer el resumen."
  failures=$(jq -r '.testFailures[]? | "- \(.testName): \(.failureText)"' build/ci/test-summary.json 2>/dev/null)
  if [[ -n "$failures" ]]; then
    echo
    echo "#### Fallos"
    echo "$failures"
  fi
} >> "$summary_file"
