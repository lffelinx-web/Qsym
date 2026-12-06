#!/usr/bin/env bash
# Coloca GoogleService-Info.plist (lfaz-qsym-dev) en QSym/ solo durante la compilación distribuida.
# Uso: scripts/dist/firebase-config.sh install | verify <plist> | cleanup
#   install: lo decodifica de QSYM_GOOGLE_SERVICE_INFO_BASE64 (secreto) y lo valida.
#   verify:  valida un plist existente (lo usa también la CI pública con plists ficticios).
# Nunca imprime la clave de API. El archivo está en .gitignore y se borra al terminar.
set -euo pipefail
umask 077
dest="QSym/GoogleService-Info.plist"

validate() { # plist → 0 si es de lfaz-qsym-dev y com.lfaz.qsym con todas las claves
  local f="$1" key value
  plutil -lint -s "$f" >/dev/null 2>&1 || { echo "::error::El plist no es válido."; return 1; }
  for key in GOOGLE_APP_ID GCM_SENDER_ID API_KEY PROJECT_ID BUNDLE_ID; do
    value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$f" 2>/dev/null || true)
    [[ -n "$value" ]] || { echo "::error::Falta $key en el plist."; return 1; }
  done
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :PROJECT_ID' "$f")" == "lfaz-qsym-dev" ]] \
    || { echo "::error::El plist no es del proyecto lfaz-qsym-dev."; return 1; }
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :BUNDLE_ID' "$f")" == "com.lfaz.qsym" ]] \
    || { echo "::error::El plist no es para com.lfaz.qsym."; return 1; }
  echo "GoogleService-Info.plist válido: lfaz-qsym-dev · com.lfaz.qsym (clave no mostrada)."
}

case "${1:-}" in
  install)
    [[ -n "${QSYM_GOOGLE_SERVICE_INFO_BASE64:-}" ]] || { echo "::error::Falta QSYM_GOOGLE_SERVICE_INFO_BASE64."; exit 1; }
    git check-ignore -q "$dest" || { echo "::error::$dest no está en .gitignore."; exit 1; }
    printf '%s' "$QSYM_GOOGLE_SERVICE_INFO_BASE64" | base64 --decode >"$dest"
    validate "$dest" || { rm -f "$dest"; exit 1; }
    ;;
  verify) validate "${2:?ruta al plist}" ;;
  cleanup) rm -f "$dest"; echo "GoogleService-Info.plist retirado." ;;
  *) echo "Uso: $0 install|verify <plist>|cleanup" >&2; exit 2 ;;
esac
