#!/usr/bin/env bash
# Impide que se versionen credenciales o material de firma.
set -euo pipefail

forbidden='(GoogleService-Info\.plist|\.p12$|\.p8$|\.cer$|\.mobileprovision$|\.provisionprofile$|\.keystore$|\.env$)'
found=$(git ls-files | grep -E "$forbidden" || true)
if [[ -n "$found" ]]; then
  echo "::error::Archivos sensibles versionados:"
  echo "$found"
  exit 1
fi

# Los módulos de dominio y presentación no pueden importar Firebase.
leaks=$(grep -RInE '^\s*import\s+Firebase' \
  Packages/QSymKit/Sources/QSymCore Packages/QSymKit/Sources/QSymIdentity \
  Packages/QSymKit/Sources/QSymMessaging Packages/QSymKit/Sources/QSymFeatures \
  Packages/QSymKit/Sources/QSymDesignSystem QSym || true)
if [[ -n "$leaks" ]]; then
  echo "::error::Dependencia directa de Firebase fuera de Infrastructure:"
  echo "$leaks"
  exit 1
fi

echo "Guardrails OK: sin credenciales versionadas ni Firebase fuera de Infrastructure."
