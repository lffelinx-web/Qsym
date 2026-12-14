#!/usr/bin/env bash
# Impide versionar credenciales, filtrar Firebase fuera de Infrastructure
# o desplegar reglas de Firestore permisivas.
set -euo pipefail
fail=0

forbidden='(GoogleService-Info\.plist|\.p12$|\.p8$|\.cer$|\.mobileprovision$|\.provisionprofile$|\.keystore$|\.env$|serviceAccount.*\.json$|-firebase-adminsdk-.*\.json$)'
found=$(git ls-files | grep -E "$forbidden" || true)
if [[ -n "$found" ]]; then
  echo "::error::Archivos sensibles versionados:"; echo "$found"; fail=1
fi

# Firebase solo puede importarse en QSymInfrastructure y sus pruebas.
leaks=$(grep -RInE '^\s*(@preconcurrency\s+)?import\s+(Firebase|FirebaseCore|FirebaseAuth|FirebaseFirestore)\b' \
  QSym Packages/QSymKit/Sources Packages/QSymKit/Tests \
  | grep -vE '^Packages/QSymKit/(Sources/QSymInfrastructure|Tests/QSymInfrastructureTests)/' || true)
if [[ -n "$leaks" ]]; then
  echo "::error::Dependencia directa de Firebase fuera de Infrastructure:"; echo "$leaks"; fail=1
fi

# Las reglas de Firestore nunca pueden conceder acceso incondicional.
if grep -nE 'allow[^;]*:\s*if\s+true\s*;|allow\s+[a-z, ]+;\s*$' firebase/firestore.rules; then
  echo "::error::firebase/firestore.rules contiene una regla permisiva."; fail=1
fi

# Solo se admiten las reglas autorizadas y verificadas: su huella debe coincidir con la aprobada.
expected=$(tr -d '[:space:]' < firebase/firestore.rules.sha256)
actual=$( (sha256sum firebase/firestore.rules 2>/dev/null || shasum -a 256 firebase/firestore.rules) | cut -d' ' -f1)
if [[ "$expected" != "$actual" ]]; then
  echo "::error::firebase/firestore.rules no coincide con la huella aprobada (firestore.rules.sha256)."
  echo "Esperada: $expected · actual: $actual. Cualquier cambio de reglas exige pruebas y actualizar la huella en el mismo commit."
  fail=1
fi

# La denegación por defecto debe seguir siendo el último bloque de reglas.
if ! tr -s ' \n' ' ' < firebase/firestore.rules | grep -qE 'match /\{document=\*\*\} \{ allow read, write: if false; \} \} \}\s*$'; then
  echo "::error::Falta la denegación por defecto final (match /{document=**} … if false)."; fail=1
fi

# Ninguna regla de lectura masiva (list) ni borrado.
if grep -nE 'allow[^:]*\b(list|delete)\b' firebase/firestore.rules; then
  echo "::error::Las reglas no pueden permitir list ni delete en el Sprint 001-B2."; fail=1
fi

# Solo autenticación anónima: el código no puede usar correo, teléfono ni otros proveedores.
providers=$(grep -RInE 'EmailAuthProvider|PhoneAuthProvider|OAuthProvider|GoogleAuthProvider|createUser\(withEmail|signIn\(withEmail|verifyPhoneNumber|sendSignInLink|signIn\(with(Custom)?Token' QSym Packages/QSymKit/Sources || true)
if [[ -n "$providers" ]]; then
  echo "::error::Proveedor de autenticación no autorizado:"; echo "$providers"; fail=1
fi

# Ninguna clave de API real de Google en el repositorio.
if git grep -nE 'AIza[0-9A-Za-z_-]{35}' -- . ':!*.md' >/dev/null; then
  echo "::error::Posible clave de API de Google versionada."; git grep -nE 'AIza[0-9A-Za-z_-]{35}' -- . ':!*.md'; fail=1
fi

# Bash 3.2 (macOS) lee un byte UTF-8 pegado a una variable como parte de su nombre (comillas
# angulares tras $nombre → variable inexistente). En los .sh debe ir entre llaves: ${nombre}.
# Con perl y no con grep -P, que el grep de macOS no tiene.
utf8vars=$(git ls-files -z -- '*.sh' | xargs -0 perl -ne 'print "$ARGV:$.: $_" if /\$[A-Za-z_]\w*[^\x00-\x7F]/; close ARGV if eof' || true)
if [[ -n "$utf8vars" ]]; then
  echo "::error::Variable pegada a un carácter no ASCII (usa \${var}; bash 3.2 la lee mal):"; echo "$utf8vars"; fail=1
fi

# Documentación sin rutas personales ni UID, y el humo nunca imprime fragmentos de UID.
scripts/ci/check-doc-privacy.sh || fail=1
if grep -nE '\$\{UID[0-9_]*:[0-9]' scripts/remote/smoke-test.sh; then
  echo "::error::smoke-test.sh imprime un fragmento de UID."; fail=1
fi

[[ $fail -eq 0 ]] && echo "Guardrails OK: sin credenciales, Firebase confinado a Infrastructure y reglas sin accesos incondicionales."
exit $fail
