# F1 · P1 y P2: despliegue de reglas y pruebas de humo remotas

> **Resultado: SATISFACTORIO.** 12 de 12 comprobaciones del plan (16 de 16 aserciones). No se
> necesitó la reversión. Las reglas de identidad siguen publicadas en `lfaz-qsym-dev`.

## P1 · Publicación (LF’AZ, consola de Firebase)

| Campo | Valor |
| --- | --- |
| Fecha y hora | 2026-12-07, **23:08 UTC** |
| Proyecto | `lfaz-qsym-dev` |
| Base de datos | `(default)` |
| Región | `northamerica-south1` |
| Plan | Spark |
| Reglas anteriores | denegación total (verificada por LF’AZ en la consola) |
| Reglas publicadas | `firebase/firestore.rules` de `identity-preview/v7`, SHA-256 `e5bd7ff55c3d2a28bc0873118b16a32ac5bdd433bda44dc5f4a1e6d79df7c35d` |
| Reversión disponible | `firebase/firestore.rules.deny-all`, SHA-256 `61a677f499ec834831baa83231084490b63a58b64608ed103e24d711e00dbff5` |
| Historial | nueva entrada activa (anotada por LF’AZ) |

## P2 · Pruebas de humo remotas

- **Ejecución:** de 23:11:11 a 23:11:17 UTC, desde la estación Windows de LF’AZ (Git Bash).
- **Espera previa:** unos 3 minutos desde la publicación, para que las reglas se propaguen.
- **Orden:**

```bash
bash scripts/remote/smoke-test.sh --remote "<GoogleService-Info.plist local de lfaz-qsym-dev>" --expect identity
```

- **Destino:** el script comprobó que el plist era de `lfaz-qsym-dev` y `com.lfaz.qsym`.
- **Peticiones:** solo REST, contra Identity Toolkit y la API de Firestore del proyecto.
- **Secretos:** la clave de API y el token se guardaron en temporales privados, que se borraron al terminar. Ninguno aparece en la salida ni en los argumentos.

| # | Comprobación del plan | Aserción | Esperado | Obtenido |
| --- | --- | --- | --- | --- |
| 1 | Sin sesión | lectura de perfil | 403 | ✅ 403 |
|   |  | listado de perfiles | 403 | ✅ 403 |
|   |  | escritura de reserva | 403 | ✅ 403 |
|   |  | registro completo | 403 | ✅ 403 |
| 2 | Alta anónima en Firebase Auth | — | 200 | ✅ 200 |
| 3 | Con sesión: lectura exacta de un perfil inexistente | — | 404 | ✅ 404 |
| 4 | Con sesión: listado de perfiles | — | 403 | ✅ 403 |
| 5 | Con sesión: lectura de una asociación ajena | — | 403 | ✅ 403 |
| 6 | Con sesión: escritura parcial (solo reserva) | — | 403 | ✅ 403 |
| 7 | Registro atómico completo (3 escrituras) | — | 200 | ✅ 200 |
| 8 | Búsqueda exacta del nombre recién creado | — | 200 | ✅ 200 |
| 9 | Segundo registro, misma sesión, otro QSym ID y otro usuario libres (como la app) | — | rechazado | ✅ 403 |
| 10 | Igual, intentando sobrescribir la asociación | — | 403 | ✅ 403 |
| 11 | No queda rastro del segundo registro | perfil | 404 | ✅ 404 |
|    |  | reserva | 404 | ✅ 404 |
| 12 | La asociación sigue apuntando al primer QSym ID | — | 200 con el ID original | ✅ 200 |

Garantía verificada en remoto: **una sesión → una identidad**. Los listados y las asociaciones
ajenas están denegados, y un registro parcial es imposible.

## Operaciones realizadas en `lfaz-qsym-dev`

| Servicio | Operación | Resultado |
| --- | --- | --- |
| Firebase Auth | 1 alta anónima (`accounts:signUp`) | creada |
| Firestore | 1 transacción de registro (commit de 3 escrituras) | aplicada |
| Firestore | lecturas, listados y escrituras de prueba denegadas | sin cambios |
| Firestore | 2 intentos de segundo registro | rechazados, sin escrituras |

## Datos de prueba creados (ficticios; no se borran sin autorización)

| Dato | Valor |
| --- | --- |
| Cuenta anónima (Firebase Auth) | UID no publicado (dato de la cuenta) |
| `profiles/ZC6XVV9377MTA61B` | `username: smoke_cq8v9opo`, nombre visible de humo |
| `usernames/smoke_cq8v9opo` | `qsymId: ZC6XVV9377MTA61B` |
| `accounts/<UID de la cuenta anónima>` | `qsymId: ZC6XVV9377MTA61B` (privada) |

Los identificadores usados en los intentos rechazados (9 y 10) no crearon ningún documento.

## Estado al terminar

- Reglas de identidad activas; reversión preparada (DEPLOYMENT-RULES-PLAN §5).
- `APPLE_UPLOAD_ENABLED=false` y PR #2 en borrador.
- Firebase en Spark.
- P3 no iniciado: pendiente de autorización.
