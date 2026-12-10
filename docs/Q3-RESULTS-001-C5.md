# Q3 · Resultados — humo remoto de las reglas 001-C (C5 de 001-C)

> **Autorización:** LF’AZ autorizó expresamente Q3 el 2026-12-10 (00:34 hora de México), **una única
> vez**, tras aprobar el cierre de la [corrección de detención inmediata](Q3-FAIL-FAST-RESULTS-001-C5.md)
> (CI 48466675076, `3382c6e`).
> **Ejecuta:** Claude, desde la estación Windows (Git Bash 5.3), con el [procedimiento de Q3](Q3-PROCEDURE-001-C5.md).
> LF’AZ, de operador y disponible para la reversión en la consola desde su iPhone.
> **Estado:** Q3 completado: **36/36**, salida 0, **sin reversión**. Q3b, Q4 y las fases siguientes
> **no están autorizadas**.
> Las capturas de LF’AZ no se publican porque contienen datos de la cuenta; aquí solo constan los valores.

## 0. Resumen

| Comprobación | Resultado |
| --- | --- |
| Ejecuciones contra Firebase real | **1** (sin reintentos) |
| Resultado | ✅ **36 correctas, 0 fallidas**, salida 0, sin `DETENIDO` |
| Índice compuesto de Q1 contra el servidor real | ✅ La lista de conversaciones respondió 200, sin `FAILED_PRECONDITION`, y contenía la conversación |
| Accesos indebidos | Ninguno: las 16 peticiones que debían denegarse → 403 |
| Reversión (Q-R) | No procede |
| Registro local de recuperación | ✅ Conservado en la estación (79 líneas, cierre `fin: salida 0`, sin tokens, claves ni UID) |
| Reglas tras Q3 | Sin publicaciones nuevas: la activa sigue siendo la de Q2 (2026-12-09 22:21 UTC) |
| Consumo | Sin variación visible a los 2 min: las métricas de *Uso* aún no reflejaban la ejecución (§5) |
| Plan | Spark, sin facturación. `APPLE_UPLOAD_ENABLED=false` |

## 1. Condiciones previas

| # | Condición (Q3-PROCEDURE §2) | Verificación |
| --- | --- | --- |
| 1 | Autorización expresa | LF’AZ, 2026-12-10 00:34 local (06:34 UTC) |
| 2 | Reglas | Última publicación 2026-12-09 16:21 local (22:21 UTC). QSym SHA-256 del editor recargado = `9e6e4ac5…8284c6d2` (candidata sin salto final), 194 líneas |
| 3 | Índice | Compuesto de `conversations` (`CICAgOjXh4EK`) **Habilitado**; exención de `messages.body` intacta |
| 4 | *Uso* inmediatamente antes | §5 |
| 5 | Reversión lista | QSym Recovery: identidad `e5bd7ff5…9df7c35d` y denegación total `61a677f4…e00dbff5` verificadas; pestaña *Reglas* abierta. LF’AZ disponible y sin usar QSym en los dos iPhone |
| 6a | Commit | `3382c6e` (CI 48466675076 en verde), igual que el remoto, sin cambios locales; `smoke-test.sh` y reglas idénticos a los del commit |
| 6b | Detención inmediata en la estación | `test-smoke-fail-fast.sh --offline` → **160 correctas, 0 fallidas**, salida 0 (Git Bash 5.3) |
| 6c | `--self-test` | 13/13 |
| 6d | Plist | Presente; proyecto `lfaz-qsym-dev` (comprobado también por el script). Ruta en `QSYM_PLIST`, solo en la sesión local |

## 2. Ejecución

```bash
bash scripts/remote/smoke-test.sh --remote "$QSYM_PLIST" --expect messaging
```

- **Inicio:** 2026-12-10 06:35:58 UTC (00:35 en México).
- **Fin:** 06:37:30 UTC.
- **Peticiones:** 33 a `firestore.googleapis.com` (`lfaz-qsym-dev`) y a `identitytoolkit.googleapis.com`.
- **Resultado:** `Resultado: 36 correctas, 0 fallidas · 2026-12-10T06:37:29Z`, salida 0.

| Bloque | Comprobaciones | Obtenido |
| --- | --- | --- |
| Sin sesión: lectura y listado de perfiles, reserva y registro | 4 | 403 · 403 · 403 · 403 |
| Alta anónima en Firebase Auth | 1 | 200 |
| Regresión de identidad | 11 | 404 · 403 · 403 · 403 · 200 · 200 · **403** (segundo registro) · 403 · 404 · 404 · 200 |
| Segunda alta anónima y registro de la identidad B | 2 | 200 · 200 |
| A lee la conversación antes de crearla | 1 | 404 |
| A abre la conversación (orden canónico, hora del servidor); B la lee | 2 | 200 · 200 |
| **Lista de A con el índice compuesto** y la contiene | 2 | **200 · 1** |
| A envía el mensaje (ULID, precondición); B lo lee exacto | 2 | 200 · 200 |
| Consultas de mensajes, ascendente y descendente, 1 mensaje en cada una | 4 | 200 · 1 · 200 · 1 |
| Negativas: suplantación, edición, borrado del mensaje y de la conversación, lectura sin sesión, conversación ajena, consulta de grupo | 7 | 403 × 7 |
| **Total** | **36** | **36 ✅** |

**Lectura:**
- Las reglas candidatas 001-C funcionan contra el servidor real exactamente como en el emulador.
- El índice compuesto de Q1 está sirviendo la consulta de lista. Era la única comprobación que no podía
  hacerse en el emulador.
- La regresión de identidad no cambia nada para la app 0.1.0 (4).

## 3. Residuos (datos ficticios; no se borran)

| Dato | Valor |
| --- | --- |
| Cuentas anónimas (Firebase Auth) | 2 · UID no publicados |
| Identidad A | `029A27A8ATD01WGA` · `@smoke_n60y1u80` (`profiles`, `usernames` y su `accounts`) |
| Identidad B | `D322FCFHQFCTN87G` · `@smoke_jsgbjj10` (`profiles`, `usernames` y su `accounts`) |
| Conversación | `conversations/dm1_029A27A8ATD01WGA_D322FCFHQFCTN87G` |
| Mensaje ficticio | `…/messages/68WCPXF261Z2YFXEPHMKJ1B71G` («Mensaje de humo ficticio») |

**Intentos rechazados por el servidor, que no crearon nada:**
- registro sin sesión `HDF4K851AH5TC4J4` · `@smoke_h2uye18p`;
- reservas `@smoke_sin_sesion` y `@smoke_parcial`;
- segundo registro `F5CQJ2ERWVCR090A` · `@smoke_ykjge0bi`;
- mensaje de suplantación `74WNECEDD3J1J3BMTH3RXTMTW3`.

Lo confirman el 403 de cada intento y las lecturas de comprobación (404) del segundo registro.

## 4. Registro local de recuperación

- `~/.qsym-smoke/smoke-messaging-20261210T063600Z-sjex2i.log` en la estación. Se conserva y **no se publica**.
- 79 líneas: cada petición (método y ruta), escrita antes de enviarla; las identidades, la conversación
  y los mensajes previstos, incluidos los intentos que debían rechazarse; cada resultado; el resumen; y
  `fin: salida 0`.
- Revisado tras la ejecución: 0 tokens, 0 claves y 0 correos. Los UID de las rutas `accounts/` aparecen
  como `«uid»`.

## 5. Consumo

*Firebase → Uso*, ventana de las últimas 24 h. Un guion indica que no se ve ningún valor numérico.

| Métrica | Base preliminar (09/12 23:10 local · 05:10 UTC) | Inmediatamente antes (10/12 00:34 · 06:34 UTC) | Después (10/12 00:38 · 06:38 UTC) |
| --- | --- | --- | --- |
| Lecturas | 86 | 103 | 103 |
| Escrituras | — | — | — |
| Eliminaciones | — | — | — |
| Listeners máximos | 2 | 2 | 2 |
| Conexiones activas máximas | 2 | 2 | 2 |
| Autorizaciones (reglas) | 6 | 6 | 6 |
| Rechazos (reglas) | 1 | 1 | 1 |
| Errores (reglas) | — | — | — |

**Lectura, sin conclusiones que los datos no permitan:**

- La captura posterior se tomó **un minuto después** de terminar y es idéntica a la previa. Pero Q3 hizo
  escrituras confirmadas por el servidor: dos registros de identidad, la conversación y el mensaje.
  Además, evaluó reglas en 31 peticiones a Firestore (15 permitidas o «no existe» y 16 denegadas). Por tanto, **las métricas de *Uso* aún
  no reflejaban la ejecución**: la consola agrega con retraso.
- **No se puede afirmar todavía el consumo de Q3.** Estimación por las operaciones realizadas: del orden
  de una decena de escrituras y unas decenas de lecturas (incluidas las `get()` de las reglas). Es muy
  inferior al 1 % de los límites diarios de Spark (50 000 lecturas y 20 000 escrituras).
- **La diferencia de +17 lecturas** entre la base preliminar y la captura previa es **anterior a Q3**.
  No se atribuye aquí a ninguna causa.
- **Pendiente:** una captura de *Uso* tomada al menos una o dos horas después (06:35–06:38 UTC) para
  registrar el consumo real. Se puede tomar en Q6 o en una anotación posterior a este informe.

## 6. Incidencias intermitentes de la CI: requisito obligatorio antes de Q4

LF’AZ ordenó registrar la nueva incidencia como **I-3**. Las tres se investigarán antes de autorizar Q4.
**Ninguna se atribuye definitivamente al entorno** mientras no haya evidencia suficiente.

| # | Apariciones (CI · intento) | Prueba o pruebas | Síntoma | Relanzamiento |
| --- | --- | --- | --- | --- |
| I-1 | 48340860970 · 1 (Q0); 48458496729 · 1 (fail-fast) | `SecurityIsolationIntegrationTests.identitySwitchInSameInstance` | El envío termina en `outcomeUnknown` en lugar de confirmarse | Verde en ambos casos |
| I-2 | 48372319812 · 2 (Q1) | `PersistenceIntegrationTests.transactionAliveBeyondGrace` | 4 intentos abandonados y 4 transacciones vivas (se esperaban 2 y 2); límite de 1 s por intento | Verde en el intento 4 |
| **I-3** | **48466675076 · 1** (`3382c6e`, solo documentación) | 4 pruebas de integración: `IdentityIntegrationTests.swift:31` (dos identidades independientes), `IdentityRulesTests.swift:65` (sin sesión), `IdentityRulesAuditTests.swift:24` (política Unicode) y `NetworkInterruptionTests.swift:28` (servidor caído, tiempo agotado y permisos) | `.timedOut` tras 63–67 s, con errores «No se ha podido establecer conexión con el servidor» hacia `127.0.0.1:<puerto efímero>`, el proxy TCP local de las pruebas de integración. Las otras 54 pruebas de integración pasaron | Verde en el intento 2 |

**Hechos y límites de I-3:**
- **Lo que consta:** el código de la app era idéntico al de `16632ed`, que pasó.
- **Lo que no permite saber:** si el fallo viene del proxy local de las pruebas (`TCPToggleProxy`), del
  emulador de Auth, de la contención del equipo de GitHub o de una condición de carrera en la preparación
  de las pruebas. Eso es lo que debe determinar la investigación.

**Criterios de la investigación,** fijados por LF’AZ al aprobar Q1:
- medir los tiempos del emulador y de las transacciones;
- distinguir entre latencia del entorno, condiciones de carrera y defectos del motor;
- no aumentar los tiempos de espera solo para obtener resultados satisfactorios;
- conservar los criterios de idempotencia, persistencia e integridad.

## 7. Estado tras Q3

- **Reglas activas:** candidata 001-C, validada contra el servidor real. No hay exposición pendiente de
  validar.
- **Residuos:** los de §3 quedan en `lfaz-qsym-dev`, sin borrar, como en F1 y C4.
- **Siguiente:** Q3b (protecciones de GitHub), con su propia autorización.
- **Requisito antes de Q4:** investigar I-1, I-2 e I-3.

## 8. Evidencia de CI

**CI 48489344284 · `9fa96e6`** (el commit que publicó este informe): **intento 2 en verde** en macOS y Windows.

| Paso | Resultado |
| --- | --- |
| Integración | 58/58 |
| C0 · C4 | 85/85 · 81/81 |
| Detención inmediata | 160/160 sin red · 113 + 21 + 12 en el emulador |

El intento 1 falló por la **segunda aparición de I-3** (`NetworkInterruptionTests.swift:28`,
`.temporarilyUnavailable`). Está registrada en [Q2-RESULTS](Q2-RESULTS-001-C5.md) §6 y en la
[propuesta de Q3b](Q3B-PROPOSAL-001-C5.md) §8.

**Anotaciones posteriores, aprobadas por LF’AZ al cerrar Q3:**
- **Consumo de Q3:** se registrará en **Q6**, con la captura de *Uso* de esa etapa.
- **Q3:** cerrado formalmente.

## 9. Restricciones respetadas

- Una sola ejecución, sin reintentos. Datos ficticios. Sin borrar datos.
- Sin cambios en reglas, índices, Auth, App Check ni el plan: Spark, sin facturación.
- Sin cambios en las protecciones de GitHub. Sin etiquetas, builds ni distribuciones. `APPLE_UPLOAD_ENABLED=false`.
- QSym no se reinstaló ni se usó en los iPhone durante Q3.
- Sin capturas con datos de la cuenta, sin rutas personales y sin UID en el repositorio.
- Q3b, Q4 y las fases siguientes no se han ejecutado.
