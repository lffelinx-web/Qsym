#!/usr/bin/env bash
# Comprueba que la distribución parte de una referencia autorizada:
#  - una etiqueta first-connection/vN (nunca una rama). Las identity-preview/vN (0.1.0) ya no se aceptan:
#    sus builds se rehacen, si hiciera falta, con el workflow de su propia etiqueta;
#  - cuyo commit tiene una ejecución de la CI pública (ci.yml) terminada con éxito.
# Uso: scripts/dist/verify-ref.sh   (en GitHub Actions; usa GH_TOKEN con permiso actions:read)
set -euo pipefail
: "${GITHUB_REF:?}" "${GITHUB_REF_TYPE:?}" "${GITHUB_SHA:?}" "${GITHUB_REPOSITORY:?}"
[[ "$GITHUB_REF_TYPE" == "tag" ]] || { echo "::error::Solo se distribuye desde etiquetas (recibido: $GITHUB_REF_TYPE $GITHUB_REF)."; exit 1; }
[[ "$GITHUB_REF" =~ ^refs/tags/first-connection/v[0-9]+(\.[0-9]+)*$ ]] \
  || { echo "::error::Etiqueta no autorizada: $GITHUB_REF (se espera first-connection/vN)."; exit 1; }
ok_runs=$(gh run list --repo "$GITHUB_REPOSITORY" --workflow ci.yml --commit "$GITHUB_SHA" --status success \
  --json databaseId -q 'length' 2>/dev/null || echo 0)
[[ "$ok_runs" -ge 1 ]] || { echo "::error::El commit $GITHUB_SHA no tiene una ejecución de CI con éxito."; exit 1; }
echo "Referencia autorizada: ${GITHUB_REF#refs/tags/} → ${GITHUB_SHA:0:12} (CI con éxito: $ok_runs ejecución/es)."
