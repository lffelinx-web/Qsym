# Firebase (QSym)

| Archivo | Uso |
| --- | --- |
| `../firebase.json` | Emulator Suite (Auth en el puerto 9099, Firestore en el 8080) y rutas de reglas e índices |
| `../.firebaserc` | Proyecto por defecto `demo-qsym`: solo existe en el emulador |
| `firestore.rules` | Reglas de seguridad. En 001-B1 deniegan todo |
| `firestore.indexes.json` | Índices (vacío) |

Arrancar el emulador en local:

```bash
npx --yes firebase-tools@15.38.1 emulators:start --only auth,firestore --project demo-qsym
```

Requiere Node.js 20 o posterior y Java 21 o posterior. La configuración del proyecto remoto está en [../docs/FIREBASE-SETUP.md](../docs/FIREBASE-SETUP.md).
