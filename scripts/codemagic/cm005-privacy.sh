#!/bin/bash
# CM-005 · Copia a la carpeta publicable solo los archivos de texto que pasan la revisión. Compatible con Bash 3.2.
# Uso: cm005-privacy.sh <directorio privado> <directorio publicable>
# No borra nada. De cada archivo retenido imprime el nombre y el motivo, nunca el texto encontrado.
# Salida: 0 todo copiado · 1 algún archivo retenido · 2 no se pudo revisar.
set -uo pipefail
from="${1:?directorio privado}"; to="${2:?directorio publicable}"; held=0
command -v perl >/dev/null 2>&1 && [[ -d "$from" && -d "$to" && ! "$from" -ef "$to" ]] || { echo "privacidad: no se puede revisar"; exit 2; }
while IFS= read -r file; do
  why=$(LC_ALL=C perl -ne '
    $h{"clave de API"}=1 if /AIza[0-9A-Za-z_-]{35}/;
    $h{"clave privada"}=1 if /-----BEGIN [A-Z ]*PRIVATE KEY-----|LS0tLS1CRUdJTi/;
    $h{"credencial asignada a una variable"}=1 if /(?:passw(?:or)?d|secret|token|api_?key|private_?key|credentials?)[\x22\x27]?\s*[=:]\s*[\x22\x27]?(?=[^\s\x22\x27]*[0-9])[A-Za-z0-9_\/+.~=-]{12,}/i;
    $h{"testigo de acceso"}=1 if /\b(?:ya29\.|gh[pousr]_[A-Za-z0-9]{20}|eyJ[A-Za-z0-9_-]{10,}\.eyJ)/;
    $h{"correo electrónico"}=1 if /\b[A-Za-z0-9._%+-]+\@(?!github\.com:|example\.)[A-Za-z0-9-]+\.(?:com|net|org|mx|es|io|dev)\b/;
    $h{"proyecto Firebase real"}=1 if /lfaz-qsym-dev\.(?:firebaseio|firebaseapp|web)|projects\/lfaz-qsym-dev/;
    $h{"texto de un mensaje"}=1 if /texto ficticio/;
    $h{"usuario de equipo personal"}=1 if m{(?:/Users/|/home/|[A-Z]:\\Users\\)(?!builder\b|runner\b|Shared\b)[A-Za-z0-9._-]+};
    while (/(?<![A-Za-z0-9_\$\/+])([A-Za-z0-9]{28})(?![A-Za-z0-9_\$\/+=])/g) { my $t=$1; $h{"posible UID"}=1 if $t=~/[a-z]/ && $t=~/[A-Z]/ && $t=~/[0-9]/ }
    END { print join(", ", sort keys %h) }' "$file") || { echo "privacidad: error al leer ${file##*/}"; exit 2; }
  if [[ -n "$why" ]]; then echo "privacidad: retenido ${file##*/} (${why})"; held=1; else cp "$file" "$to/" || exit 2; fi
done < <(find "$from" -maxdepth 1 -type f \( -name '*.log' -o -name '*.txt' -o -name '*.json' \) | sort)
[[ $held -eq 0 ]] && echo "privacidad: sin hallazgos"
exit $held
