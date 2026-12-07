#!/usr/bin/env bash
# Oculta el nombre de la persona titular de los certificados de Apple en registros e informes públicos.
#   «Apple Distribution: Nombre Apellidos (TEAMID1234)» → «Apple Distribution: [titular oculto] (TEAMID1234)»
# Cubre identidades Apple/iPhone Distribution/Development/Developer y Developer ID, correos electrónicos
# y secuencias hexadecimales largas (0x…: un CN no ASCII aparece así en los requisitos designados).
#
# Uso:
#   … | scripts/dist/redact.sh            filtro (stdin → stdout)
#   scripts/dist/redact.sh --files DIR    reescribe en su sitio todos los archivos de texto de DIR
set -euo pipefail
expr_hex='s/0x[0-9A-Fa-f]{8,}/0x[oculto]/g'   # p. ej., el CN en hexadecimal dentro de un requisito designado
expr_mail='s/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[correo oculto]/g'
expr='s/((Apple|iPhone) (Distribution|Development|Developer)|Developer ID (Application|Installer)): [^():"]+ \(([A-Z0-9]{10})\)/\1: [titular oculto] (\5)/g'
if [[ "${1:-}" == "--files" ]]; then
  dir="${2:?directorio requerido}"
  [[ -d "$dir" ]] || exit 0
  while IFS= read -r -d '' f; do
    if LC_ALL=C grep -Iq . "$f" 2>/dev/null; then
      sed -E -e "$expr" -e "$expr_mail" -e "$expr_hex" "$f" >"$f.redact" && mv -f "$f.redact" "$f"
    fi
  done < <(find "$dir" -type f -print0)
else
  sed -E -e "$expr" -e "$expr_mail" -e "$expr_hex"
fi
