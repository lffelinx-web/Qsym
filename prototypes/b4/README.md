# Prototipo aislado del Sprint 001-B4.0

Reglas **experimentales** para comprobar en Firebase Emulator Suite las capacidades del
lenguaje de reglas en las que se apoya la propuesta del 001-B4. Proyecto `demo-qsym-b4`.

- No son las reglas del producto. `firebase/firestore.rules` (huella aprobada `e5bd7ff5…`) no cambia.
- Nunca se despliegan. No contienen credenciales.
- `capabilities.test.mjs`: pruebas en Node (`node:test`, `fetch`), sin dependencias npm.
- Se ejecutan en `.github/workflows/b4-prototype.yml` (Linux) con:
  `npx firebase-tools@15.38.1 emulators:exec --config prototypes/b4/firebase.json --only auth,firestore --project demo-qsym-b4 "node --test prototypes/b4/capabilities.test.mjs"`

Resultados e interpretación: `docs/SPRINT-001-B4.0-REPORT.md`.
