# Borrador 001-C · C0 (no desplegado)

- `firestore.rules`: las reglas de identidad aprobadas (`firebase/firestore.rules`, sin cambios) más el bloque de mensajería de SPEC-001-C rev. 3, entre los marcadores `>>> 001-C BORRADOR C0` y `<<< 001-C BORRADOR C0`.
- `firestore.indexes.json`: el índice compuesto de `conversations` y la exención de `messages.body` (§7).
- `firebase.c0-draft.json` (en la raíz) los carga en el emulador.

**Solo se usan en el emulador** (`scripts/ci/check-c0-messaging-rules.sh`). Las reglas remotas
y `firebase/firestore.rules` no cambian. Desplegar cualquiera de estos archivos requiere
autorización expresa de LF’AZ.
