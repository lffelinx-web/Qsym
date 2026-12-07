#!/usr/bin/env bash
# Oculta datos personales en registros e informes públicos.
#  1. Identidades de Apple: «Apple Distribution: Nombre Apellidos (TEAMID1234)» →
#     «Apple Distribution: [titular oculto] (TEAMID1234)» (Distribution/Development/Developer, Developer ID).
#  2. Correos electrónicos y secuencias hexadecimales largas (0x…: un CN no ASCII en un requisito designado).
#  3. Si existe $QSYM_PRIVATE_NAMES (archivo privado del trabajo, escrito por cn-normalization.py a partir
#     del certificado de firma), cada nombre que contiene, en NFC y en NFD, se sustituye literalmente
#     por «[titular oculto]» dondequiera que aparezca (también como nombre del equipo). En modo --files,
#     un archivo que aún lo contenga tras la sustitución se ELIMINA del informe (barrera de seguridad).
#
# Uso:
#   … | scripts/dist/redact.sh            filtro (stdin → stdout)
#   scripts/dist/redact.sh --files DIR    reescribe en su sitio todos los archivos de texto de DIR
set -euo pipefail
expr_hex='s/0x[0-9A-Fa-f]{8,}/0x[oculto]/g'
expr_mail='s/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/[correo oculto]/g'
expr='s/((Apple|iPhone) (Distribution|Development|Developer)|Developer ID (Application|Installer)): [^():"]+ \(([A-Z0-9]{10})\)/\1: [titular oculto] (\5)/g'
names="${QSYM_PRIVATE_NAMES:-${RUNNER_TEMP:+$RUNNER_TEMP/qsym-private-names.txt}}"
have_names=false; [[ -n "$names" && -s "$names" ]] && command -v python3 >/dev/null && have_names=true

# Sustitución literal de los nombres privados (stdin → stdout). Sin el archivo, no hace nada.
scrub_names() {
  if [[ "$have_names" == true ]]; then
    QSYM_NAMES_FILE="$names" python3 -c '
import os, sys
names = [n for n in open(os.environ["QSYM_NAMES_FILE"], encoding="utf-8").read().splitlines() if len(n) >= 3]
data = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
for n in sorted(names, key=len, reverse=True):
    data = data.replace(n, "[titular oculto]")
sys.stdout.buffer.write(data.encode("utf-8", "surrogateescape"))'
  else
    cat
  fi
}
contains_names() { # archivo → 0 si aún contiene algún nombre privado
  [[ "$have_names" == true ]] || return 1
  QSYM_NAMES_FILE="$names" python3 -c '
import os, sys
names = [n.encode() for n in open(os.environ["QSYM_NAMES_FILE"], encoding="utf-8").read().splitlines() if len(n) >= 3]
data = open(sys.argv[1], "rb").read()
sys.exit(0 if any(n in data for n in names) else 1)' "$1"
}

if [[ "${1:-}" == "--files" ]]; then
  dir="${2:?directorio requerido}"
  [[ -d "$dir" ]] || exit 0
  while IFS= read -r -d '' f; do
    if LC_ALL=C grep -Iq . "$f" 2>/dev/null; then
      sed -E -e "$expr" -e "$expr_mail" -e "$expr_hex" "$f" | scrub_names >"$f.redact" && mv -f "$f.redact" "$f"
    fi
    if contains_names "$f"; then
      echo "::warning::Se elimina del informe un archivo que seguía conteniendo el nombre del titular: $(basename "$f")"
      rm -f -- "$f"
    fi
  done < <(find "$dir" -type f -print0)
else
  sed -E -e "$expr" -e "$expr_mail" -e "$expr_hex" | scrub_names
fi
