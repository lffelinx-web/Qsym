#!/bin/bash
# CM-005 · Ejecuta un paso sin enviar su salida a la consola de Codemagic. Compatible con Bash 3.2.
# Uso: cm005-step.sh [--mostrar] <nombre> <orden…>
# La salida completa queda en una carpeta privada y, tras la revisión de privacidad, se copia a build/ci/cm005-pasos.
# Con --mostrar, la consola recibe además la salida normal ya revisada: solo para scripts propios, cuyos mensajes son
# fijos. La de errores, donde escriben las herramientas externas, nunca se muestra: los patrones no lo reconocen todo.
# Si algo se retiene, la consola recibe solo el motivo. Devuelve el código de la orden.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); print=0
if [[ "${1:-}" == --mostrar ]]; then print=1; shift; fi
name="${1:?nombre}"; shift; private="build/cm005-pasos-privado/$name"; public=build/ci/cm005-pasos
if [[ -e "$private" ]]; then echo "ERROR: el paso ya se ejecutó; no se admiten repeticiones"; exit 20; fi
mkdir -p "$private" || exit 20
"$@" < /dev/null > "$private/$name.log" 2> "$private/$name-errores.log"; rc=$?
mkdir -p "$public"; "$here/cm005-privacy.sh" "$private" "$public" 2>/dev/null; review=$?
if [[ $print -eq 1 && -e "$public/$name.log" ]]; then cat "$public/$name.log"; fi
echo "paso ${name}: código ${rc}"
if [[ $review -eq 2 && $rc -eq 0 ]]; then rc=20; fi
exit "$rc"
