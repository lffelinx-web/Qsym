#!/usr/bin/env bash
# Inyector de fallos para test-smoke-fail-fast.sh. Se interpone entre smoke-test.sh y su transporte
# (el curl real hacia el emulador local, un curl guionizado o mock-transport.sh) y NUNCA abre una
# conexión por sí mismo.
#
# Variables:
#   QSYM_FI_STATE  directorio de estado del caso (obligatorio): count, requests, secrets
#   QSYM_FI_NEXT   transporte siguiente (obligatorio)
#   QSYM_FI_LOOPBACK_ONLY=1  solo reenvía a 127.0.0.1, localhost o [::1] (modo emulador)
#   QSYM_FI_AT     posición (1, 2, …) de la petición que se altera; 0 o vacío = ninguna
#   QSYM_FI_KIND   429 | 500 | 503   respuesta sin reenviar, con cuerpo de error «canario»
#                  flip              reenvía y sustituye el código por QSYM_FI_CODE, cuerpo «canario»
#                  emptybody         reenvía, conserva el código y vacía el cuerpo ([] o {})
#                  docs              reenvía, conserva el código y devuelve un documento ajeno
#                  noresp            sin respuesta (como un corte de red)
#                  hang              reenvía tras QSYM_FI_HANG segundos (pruebas de interrupción)
#
# El cuerpo «canario» contiene a propósito lo que nunca debe aparecer en la salida de smoke-test.sh:
# el UID y el token de la última alta anónima, la clave de API y datos con forma de clave y de correo.
set -uo pipefail
st="${QSYM_FI_STATE:?QSYM_FI_STATE requerido}"
next="${QSYM_FI_NEXT:?QSYM_FI_NEXT requerido}"
[[ "${1:-}" == "--version" ]] && exec "$next" "$@"

out=""; url=""; method="GET"; prev=""
for a in "$@"; do
  case "$prev" in
    -o) out="$a" ;;
    -X) method="$a" ;;
    -H) [[ "$a" == @* && -f "${a#@}" ]] && sed -nE 's/^X-Goog-Api-Key: *(.+)$/\1/p' "${a#@}" | tr -d '\r' >>"$st/secrets" ;;
  esac
  [[ "$a" =~ ^[A-Za-z][A-Za-z0-9+.-]*:// ]] && url="$a"
  prev="$a"
done

if [[ "${QSYM_FI_LOOPBACK_ONLY:-}" == 1 && ! "$url" =~ ^http://(127\.0\.0\.1|localhost|\[::1\]): ]]; then
  echo "inyector: destino no local rechazado" >&2; exit 91
fi

n=$(( $(cat "$st/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" >"$st/count"
path="${url#*://}"; path="/${path#*/}"; path="${path%%\?*}"
echo "$n $method ${path##*/documents}" >>"$st/requests"

forward() { "$next" "$@"; }
capture() { # guarda el UID y el token de una alta anónima para comprobar después que no se filtran
  [[ "$url" == *accounts:signUp && -f "$out" ]] || return 0
  sed -nE 's/.*"localId": *"([^"]+)".*/\1/p; s/.*"idToken": *"([^"]+)".*/\1/p' "$out" >>"$st/secrets"
}
canary() { # código → cuerpo de error con datos sensibles
  local uid tok key
  uid=$(sed -n 's/^uid=//p' "$st/last" 2>/dev/null); tok=$(sed -n 's/^tok=//p' "$st/last" 2>/dev/null)
  key=$(head -1 "$st/secrets" 2>/dev/null)
  # Lo corto primero y el token (largo) al final: así el recorte a 240 caracteres no oculta lo demás.
  printf '{"error":{"code":%s,"message":"Fallo simulado. clave %s · AIzaSyCANARYcanary0000000 · persona.canario@example.com · accounts/%s · Bearer %s","status":"SIMULADO"}}' \
    "$1" "${key:-sin-clave}" "${uid:-sin-uid}" "${tok:-sin-token}" >"$out"
}
remember() { # última alta anónima, para el canario
  [[ "$url" == *accounts:signUp && -f "$out" ]] || return 0
  local u t
  u=$(sed -nE 's/.*"localId": *"([^"]+)".*/\1/p' "$out" | head -1); t=$(sed -nE 's/.*"idToken": *"([^"]+)".*/\1/p' "$out" | head -1)
  [[ -n "$u" ]] && printf 'uid=%s\ntok=%s\n' "$u" "$t" >"$st/last"
  return 0
}

if [[ -n "${QSYM_FI_AT:-}" && "$n" == "${QSYM_FI_AT}" ]]; then
  echo "$n ${QSYM_FI_KIND:?QSYM_FI_KIND requerido}" >>"$st/injected"
  case "$QSYM_FI_KIND" in
    429|500|503) canary "$QSYM_FI_KIND"; printf '%s' "$QSYM_FI_KIND"; exit 0 ;;
    flip) forward "$@" >/dev/null; capture; remember; canary "${QSYM_FI_CODE:?}"; printf '%s' "$QSYM_FI_CODE"; exit 0 ;;
    emptybody) code=$(forward "$@"); capture
      if [[ "$url" == *:runQuery ]]; then printf '[]' >"$out"; else printf '{}' >"$out"; fi
      printf '%s' "$code"; exit 0 ;;
    docs) code=$(forward "$@"); capture
      printf '[{"document":{"name":"projects/demo/databases/(default)/documents/conversations/ajena"}}]' >"$out"
      printf '%s' "$code"; exit 0 ;;
    noresp) exit 7 ;;
    hang) sleep "${QSYM_FI_HANG:-3}" ;;
    *) echo "inyector: tipo desconocido ${QSYM_FI_KIND}" >&2; exit 92 ;;
  esac
fi
code=$(forward "$@"); rc=$?
capture; remember
printf '%s' "$code"
exit "$rc"
