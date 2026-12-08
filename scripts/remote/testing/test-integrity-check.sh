#!/usr/bin/env bash
# Ensayo de Test-QSymIdentityIntegrity.ps1 en Firebase Emulator Suite (demo-qsym), dentro de
# `firebase emulators:exec`. Nunca contacta el proyecto remoto.
#   1. Crea una identidad con el script de humo (camino real de la app: registro atómico).
#   2. La comprobación debe pasar con 1 identidad.
#   3. Se corrompen los datos con escrituras administrativas DEL EMULADOR (reserva huérfana y
#      perfil sin cuenta): la comprobación debe fallar y señalar ambos documentos.
set -euo pipefail
: "${FIRESTORE_EMULATOR_HOST:?Ejecutar dentro de firebase emulators:exec}"
[[ "$FIRESTORE_EMULATOR_HOST" =~ ^(127\.0\.0\.1|localhost):[0-9]+$ ]] || { echo "Emulador no local." >&2; exit 1; }
command -v pwsh >/dev/null || { echo "::error::Falta PowerShell (pwsh) en el runner."; exit 1; }
check="scripts/remote/Test-QSymIdentityIntegrity.ps1"
fail=0; ok() { echo "✅ $1"; }; bad() { echo "❌ $1"; fail=1; }

scripts/remote/smoke-test.sh --emulator --expect identity >/dev/null
if out=$(pwsh -NoProfile -File "$check" -Emulator -ExpectIdentities 1 2>&1); then ok "Datos coherentes: la comprobación pasa con 1 identidad"; else bad "Datos coherentes rechazados"; echo "$out"; fi
grep -q 'smoke_' <<<"$out" && grep -q 'ficticia' <<<"$out" && ok "Inventario de la identidad de humo marcado como ficticio" || bad "Inventario incorrecto"

base="http://$FIRESTORE_EMULATOR_HOST/v1/projects/demo-qsym/databases/(default)/documents"
admin() { curl -sS -o /dev/null -w '%{http_code}' -X PATCH -H 'Authorization: Bearer owner' -H 'Content-Type: application/json' "$base/$1" --data "$2"; }
[[ "$(admin usernames/huerfano_x '{"fields":{"qsymId":{"stringValue":"0000000000000000"}}}')" == 200 ]] || bad "No se pudo preparar la reserva huérfana"
[[ "$(admin profiles/ZZZZZZZZZZZZZZZZ '{"fields":{"qsymId":{"stringValue":"ZZZZZZZZZZZZZZZZ"},"username":{"stringValue":"sin_cuenta"},"displayName":{"stringValue":"X"},"createdAt":{"timestampValue":"2026-01-01T00:00:00Z"}}}')" == 200 ]] || bad "No se pudo preparar el perfil sin cuenta"

if out=$(pwsh -NoProfile -File "$check" -Emulator 2>&1); then bad "Datos corrompidos aceptados"; echo "$out"; else ok "Datos corrompidos: la comprobación falla"; fi
grep -q 'usernames/huerfano_x → profiles/0000000000000000 no existe' <<<"$out" && ok "Detecta la reserva huérfana" || bad "No detecta la reserva huérfana"
grep -q 'profiles/ZZZZZZZZZZZZZZZZ tiene 0 asociaciones' <<<"$out" && ok "Detecta el perfil sin cuenta" || bad "No detecta el perfil sin cuenta"
grep -q 'no sigue el patrón de datos ficticios' <<<"$out" && ok "Avisa de nombres fuera del patrón ficticio" || bad "No avisa de nombres no ficticios"
grep -qiE 'Bearer|owner' <<<"$out" && bad "La salida contiene credenciales" || ok "La salida no contiene credenciales"
echo "Resultado: $([[ $fail -eq 0 ]] && echo 'comprobación de integridad ensayada' || echo 'FALLOS en el ensayo de integridad')"
exit $fail
