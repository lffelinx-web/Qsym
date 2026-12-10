#!/usr/bin/env bash
# Impide publicar en la documentación rutas personales y UID (o fragmentos de UID) de Firebase Auth.
# Uso: check-doc-privacy.sh [ruta…]   (por defecto: docs/, ROADMAP.md y README.md)
# Se admiten las rutas de los equipos de GitHub (/Users/runner/…, /home/runner/…) y los marcadores
# genéricos (C:\Users\…, "$QSYM_PLIST").
set -euo pipefail
[[ $# -gt 0 ]] || set -- docs ROADMAP.md README.md
targets=(); for p in "$@"; do [[ -e "$p" ]] && targets+=("$p"); done
[[ ${#targets[@]} -gt 0 ]] || { echo "Sin documentos que revisar."; exit 0; }
status=0
report() { # descripción, coincidencias
  [[ -z "$2" ]] && return 0
  echo "::error::$1:"; sed 's/^/  /' <<<"$2"; status=1
}
scan() { grep -rnE --include='*.md' --include='*.txt' --include='*.log' "$1" "${targets[@]}" 2>/dev/null || true; }

# 1. Rutas de usuario (Windows, Git Bash, macOS y Linux), salvo las de los equipos de GitHub.
report "Ruta personal en la documentación" "$(scan '([A-Za-z]:\\Users\\|/Users/|/home/)[A-Za-z0-9._-]+' \
  | grep -vE '(/Users/|/home/)(runner|Shared)(/|$)' || true)"
# 2. Fragmentos de UID: «(cuenta Ab3dE9…)», «UID que empieza por `jlvpXw…`», «<UID jlvpXw…>».
report "Fragmento de UID en la documentación" "$(scan '\(cuenta [A-Za-z0-9]{4,}…\)|UID[^|.]{0,40}[A-Za-z0-9]{4,}…' || true)"
# 3. UID completos de Firebase Auth: 28 caracteres alfanuméricos con minúsculas, mayúsculas y dígitos.
uid_scan() { # imprime archivo:línea:token para cada token de 28 caracteres con minúsculas, mayúsculas y dígitos
  find "${targets[@]}" -type f \( -name '*.md' -o -name '*.txt' -o -name '*.log' \) -print0 2>/dev/null \
    | xargs -0 perl -ne 'while (/(?<![A-Za-z0-9_])([A-Za-z0-9]{28})(?![A-Za-z0-9_])/g) { my $t = $1;
        print "$ARGV:$.: $t\n" if $t =~ /[a-z]/ && $t =~ /[A-Z]/ && $t =~ /[0-9]/ } close ARGV if eof' || true
}
report "Posible UID de Firebase en la documentación" "$(uid_scan)"

[[ $status -eq 0 ]] && echo "✅ Documentación sin rutas personales ni UID (${targets[*]})"
exit $status
