#!/usr/bin/env bash
# Extrae las capturas (adjuntos keepAlways de XCUITest) del .xcresult de pruebas.
set -uo pipefail
bundle="build/ci/Test.xcresult"
out="build/ci/screenshots"
summary="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
mkdir -p "$out"
if [[ ! -d "$bundle" ]]; then
  echo "Sin $bundle: no hay capturas." >> "$summary"; exit 0
fi
xcrun xcresulttool export attachments --path "$bundle" --output-path "$out" || { echo "::warning::No se pudieron exportar los adjuntos."; exit 0; }
# Renombra cada captura con su nombre sugerido (manifest.json).
if [[ -f "$out/manifest.json" ]]; then
  jq -r '.[].attachments[]? | "\(.exportedFileName)\t\(.suggestedHumanReadableName)"' "$out/manifest.json" | while IFS=$'\t' read -r file name; do
    [[ -f "$out/$file" ]] && mv -f "$out/$file" "$out/${name// /_}" 2>/dev/null
  done
fi
{
  echo "### Capturas del simulador"
  ls -1 "$out" | grep -viE "manifest" | sed "s/^/- /" || true
} >> "$summary"
exit 0
