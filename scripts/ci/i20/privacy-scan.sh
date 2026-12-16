#!/usr/bin/env bash
# I-20 · Revisión de privacidad previa a cualquier publicación de artefactos (K3-011, condición 7).
#
# Es la última barrera, no la primera: las sondas y la instrumentación solo emiten etiquetas fijas,
# duraciones y códigos de error saneados. Este control falla el job si, aun así, aparece:
#   · un fichero de tipo no permitido (solo texto: .log .txt .json .jsonl .md .csv .tsv);
#   · un fichero binario, aunque tenga extensión permitida;
#   · un JWT (también sin firma), una cabecera Bearer, una clave de API de Google, un token de GitHub,
#     una clave privada PEM o una dirección de correo.
# No imprime la coincidencia, solo el fichero y el tipo de hallazgo.
# Salida: 0 limpio · 1 hallazgos · 2 uso incorrecto. Compatible con bash 3.2.
set -uo pipefail
dir="${1:-}"
[[ -n "$dir" && -d "$dir" ]] || { echo "uso: privacy-scan.sh DIRECTORIO" >&2; exit 2; }

findings=0
report() { echo "privacy-scan: HALLAZGO · ${2} · ${1}"; findings=$((findings + 1)); }

patterns=(
  # JWT con o sin firma (alg none, emulador): basta la cabecera JSON codificada («{"», «{ », «{\n»,
  # «{\r», «{\t») y el segmento de carga; la firma y el punto final son opcionales (OBS-A2L-02).
  'jwt|(^|[^A-Za-z0-9_+/-])(eyJ|eyA|ewo|ew0|ewk)[A-Za-z0-9_+/-]{4,}={0,2}\.[A-Za-z0-9_+/-]{4,}'
  'cabecera Bearer|[Bb]earer [A-Za-z0-9._~+/=-]{12,}'
  'clave de API de Google|AIza[0-9A-Za-z_-]{35}'
  'token de GitHub|(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})'
  'clave privada|-----BEGIN [A-Z ]*PRIVATE KEY-----'
  'dirección de correo|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
)

while IFS= read -r -d '' file; do
  case "$file" in
    *.log|*.txt|*.json|*.jsonl|*.md|*.csv|*.tsv) ;;
    *) report "$file" "tipo de fichero no permitido"; continue ;;
  esac
  # Un byte NUL delata contenido binario (bash no admite NUL en argumentos: se compara con tr).
  if [[ "$(LC_ALL=C tr -d '\000' < "$file" | wc -c | tr -d ' ')" != "$(wc -c < "$file" | tr -d ' ')" ]]; then
    report "$file" "contenido binario"; continue
  fi
  for entry in "${patterns[@]}"; do
    kind="${entry%%|*}"; regex="${entry#*|}"
    if [[ "$kind" == "dirección de correo" ]]; then
      # Se descartan nombres de recursos con escala (AppIcon60x60@2x.png), que no son direcciones.
      if LC_ALL=C grep -oaE -e "$regex" -- "$file" | LC_ALL=C grep -qvE '@[0-9]x[.~]|\.(png|jpe?g|pdf|heic|car|plist|strings)$'; then
        report "$file" "$kind"
      fi
    elif LC_ALL=C grep -qaE -e "$regex" -- "$file"; then
      report "$file" "$kind"
    fi
  done
done < <(find "$dir" -type f -print0)

# Los paquetes .xcresult son directorios: se rechazan aunque no contengan ficheros sueltos.
while IFS= read -r -d '' bundle; do report "$bundle" "paquete .xcresult no permitido"; done \
  < <(find "$dir" -type d -name '*.xcresult' -print0)

if [[ $findings -gt 0 ]]; then
  echo "privacy-scan: ${findings} hallazgos; no se publica nada."
  exit 1
fi
echo "privacy-scan: limpio ($(find "$dir" -type f | wc -l | tr -d ' ') ficheros)."
