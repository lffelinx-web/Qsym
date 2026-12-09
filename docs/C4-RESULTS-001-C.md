# Resultados de C4 · Seguridad y aislamiento (Sprint 001-C «First Connection»)

> **Resultado: C4 cumple sus objetivos en el emulador y las dos observaciones de LF’AZ sobre C3 quedan
> resueltas.** C5 no empieza sin autorización.
>
> - Rama: `sprint/001-c-first-connection`. Nada fusionado.
> - CI en verde sobre `5e397a6`: [48255941223](https://github.com/lffelinx-web/Qsym/actions/runs/48255941223).
> - Nada desplegado: las reglas y los índices remotos no cambian. Las reglas candidatas solo se cargan en el emulador.
> - Nada distribuido: `APPLE_UPLOAD_ENABLED=false`, Firebase en Spark.
> - Solo datos ficticios. Las identidades existentes no se tocaron.
> - Sin Conexiones, Vínculos, QSYK, publicaciones, QSym Pulse ni criptografía experimental. Interfaz provisional.

## 1. Observaciones de C3 (resueltas antes del cierre de C4)

### Observación 1 · Sin degradación silenciosa a memoria

| Antes | Ahora |
| --- | --- |
| Si `Application Support/QSym/<QSymID>/` no se podía crear, la sesión usaba outbox y caché **en memoria** sin avisar | La sesión queda **sin almacenamiento** (`UnavailableOutboxStore`, `UnavailableMessageCache`): toda escritura falla con `storageUnavailable` o `insufficientStorage` |

- **Envíos:** no se puede enviar nada que no esté en disco. El mensaje no aparece como pendiente, el **texto se queda en el campo** y se muestra el motivo.
- **Aviso:** la conversación lo muestra **desde el principio** (`storageNotice`): «QSym no puede guardar mensajes en este dispositivo ahora mismo, así que no se pueden enviar. Tu texto se conserva. Libera espacio o vuelve a abrir QSym.»
- **Recepción:** el sincronizador informa `storageProblem` y el cursor no avanza.
- **Recuperación:** una sesión sin almacenamiento no se guarda en el registro, así que la siguiente vez se vuelve a intentar crear la carpeta. Si se puede, la sesión persiste en disco.
- **Pruebas:** carpeta no creable → nada se envía y nada se guarda en memoria; al recuperarse, el mensaje está en disco y hay una sola sesión; sin espacio al crear la carpeta → `insufficientStorage`; sincronizador → `storageProblem` sin cursor; ViewModel → aviso inicial, texto conservado y cero envíos.

### Observación 2 · Transacción viva más allá del margen de 60 s

Escenario: el intento 1 agota su tiempo, pasa el margen de gracia y el motor **abandona** la espera. Empieza el intento 2 con el **mismo MessageID** mientras la transacción 1 sigue viva. Las transacciones se retienen con compuertas, sin depender de tiempos.

| Caso (unitarias, a escala: límite 100 ms y margen 300 ms) | Resultado |
| --- | --- |
| La vieja confirma después de que el nuevo intento ya confirmó | Recibo tardío `alreadyStored`, sigue `sent`, 1 documento; el mensaje posterior no se adelantó (FIFO) |
| La vieja falla (definitivo) después del éxito del nuevo | Se descarta; sigue `sent` |
| Dos transacciones vivas a la vez: confirma la vieja y después falla la nueva | `sent` con el recibo de la vieja; **no hay tercer intento**; 1 documento; `maxAliveTransactions = 2` |
| La vieja falla mientras la nueva sigue viva | Se descarta (no es el intento vigente); decide la nueva → `sent` |
| La vieja confirma después de que la nueva fallara definitivamente | `failed` → `sent`: **sin pérdida** |
| Cinco mensajes con el primero retenido | Nada se adelanta durante el margen; después salen en orden y una vez |

**Con Firestore real (emulador):** dos transacciones abandonadas tras el margen y nuevos intentos con el mismo ID.
- La transacción vieja llega al servidor después y devuelve `alreadyStored`.
- Resultado: 3 documentos para 3 mensajes, en orden FIFO, sin estados `failed` y con `sent` como estado final.
- Métricas: `attempts 5 · lateReceipts 2 · abandonedAttempts 2 · maxAliveTransactions 2 · definitiveFailures 0`.

Métricas nuevas del motor: `abandonedAttempts` y `maxAliveTransactions`.

## 2. Batería negativa de seguridad

Reglas candidatas: `firebase/drafts/001-c/firestore.rules`, con huella `8a4c51d9…be31f` verificada en cada commit. Son las reglas de identidad aprobadas **sin cambios** más el bloque de mensajería. **No hubo que cambiar ninguna regla.**

| Batería (emulador) | Casos | Resultado |
| --- | --- | --- |
| C0 (§4.2, §4.3, §5.2, §5.3, §15 P1): orden canónico, lectura ajena, concurrencia, ULID, límites, bytes, cursores | 85 | ✅ **85/85** |
| **C4 nueva** (`test-c4-negative-rules.sh`) | 81 | ✅ **81/81** |
| Humo de identidad y mensajería (`smoke-test.sh --expect messaging`) | 35 | ✅ **35/35** |

**Lo que cubre la batería C4:**

1. **Conversaciones ajenas: ni lectura ni existencia (15 casos; 2 más de preparación).**
   - Un tercero recibe 403 al leer una conversación y sus mensajes, también los inexistentes, para no revelar si existen.
   - También recibe 403 en consultas con límite o filtro, en la lista de otro (`array-contains` y `array-contains-any`) y en `batchGet`.
   - La consulta de grupo de colecciones sobre `messages` se deniega a todos, también al propio miembro.
   - Se deniega el acceso sin sesión y sin identidad.
2. **Suplantación (9 casos).** Escribir como otro miembro, como un tercero, sin identidad o sin sesión; usar el UID de Firebase o el QSym ID en minúsculas como remitente; usar un `createdBy` ajeno.
3. **Identificadores y documentos malformados (25 casos).**
   - IDs con minúsculas, I, L, O, U, guion o caracteres no ASCII.
   - `body` como lista, mapa o nulo; sin `body` o sin `senderId`; `senderId` numérico; `clientCreatedAt` nulo; campos anidados de más; `createdAt` como texto.
   - `cid` malformados.
   - `members` numéricos o como mapa, sin `members` o sin `createdBy`, y QSym ID de 15 caracteres.
4. **Modificaciones y eliminaciones no autorizadas (16 casos).**
   - Editar con `updateMask`, cambiar el remitente, añadir campos, reescribir `createdAt` con una transformación, sobrescribir con `exists:true`.
   - Borrar como autor, como otro miembro o como tercero, y borrar dentro de un commit.
   - Añadir un miembro (máscara o `arrayUnion`), cambiar `createdBy`, borrar la conversación.
   - Después se comprueba que la conversación y el mensaje **siguen intactos**.
5. **Lotes atómicos (6 casos).** Crear la conversación y su primer mensaje en el mismo commit se rechaza; un lote con un mensaje válido y otro suplantado se rechaza entero, y **el válido no queda escrito**.
6. **Denegación por defecto (8 casos).** Colecciones y subcolecciones no previstas, escrituras sobre la identidad ajena, borrar la propia reserva, leer asociaciones ajenas y listar perfiles.

## 3. Aislamiento del almacenamiento local y de la caché del SDK

| Prueba (integración con emulador) | Evidencia |
| --- | --- |
| **Listeners concurrentes de la misma identidad sin red:** dos sincronizadores y un listener directo; una escritura local directa en el SDK, pendiente y suplantada | Sin red, la caché propia tiene solo los 3 confirmados; la escritura pendiente tiene **0 emisiones** y nunca entra en la caché propia. Al reconectar, el servidor **la rechaza** y la caché propia = servidor (5) |
| **Otra identidad en la misma instancia del SDK** (cierre de sesión y nueva identidad anónima) | La caché del SDK tiene 3 mensajes de A–B y emite **0 a C**; el servidor devuelve `notAllowed`; la caché propia de C queda vacía; la de B, intacta (3) |
| C3 (regresión) | Sin red → 0 emisiones de la caché del SDK; otra identidad en otra carpeta → 0 |

Conclusión: la interfaz solo se alimenta de la caché propia de cada identidad. La única función de §16.2 nunca emite instantáneas de la caché del SDK ni con escrituras pendientes, tampoco con listeners concurrentes.

## 4. Consumo de operaciones de Firestore (§8)

Instrumentación nueva: `FirestoreOperationMetrics` cuenta, por operación, las peticiones, los documentos leídos y las escrituras. La prueba usa contadores propios para no mezclarse con otras suites en paralelo. Las lecturas de las reglas (`get`/`exists`) no se ven desde el cliente y se estiman en 2 por petición, como en §8.

**Escenario medido:** 25 mensajes, 1 apertura, 2 escuchas, 1 reconexión y 1 página de historial.

| Medida | Valor |
| --- | --- |
| Peticiones | 84 |
| Lecturas de documentos | 81–82 (según la ejecución) |
| Lecturas de reglas (estimadas) | ≈ 168 |
| **Total** | **≈ 249–250 lecturas · 26 escrituras** (1 conversación + 25 mensajes, ninguna de más) |
| **Por mensaje** | **≈ 10,0 lecturas**, igual a la estimación de §8 |
| Proyección: validación de C5 (≈ 200 mensajes) | ≈ 2 000 lecturas, **4 %** de las 50 000 diarias de Spark |
| Proyección: escenario intensivo (1 000 mensajes) | ≈ 10 000 lecturas, **20 %** |

El reparto por operación (apertura, envío, relectura, en vivo y páginas) se imprime en la evidencia de la CI.

## 5. Reglas de identidad intactas

- `firebase/firestore.rules` sigue con su huella aprobada `e5bd7ff5…c35d`. La CI lo comprueba en tres pasos: guardrails, ensayo de despliegue y C0–C4.
- La candidata, quitando el bloque 001-C, **es byte a byte** igual a las reglas de identidad.
- Regresión de identidad (P2 12/12, 16 aserciones): en verde con la candidata (dentro del humo `messaging`, 35/35) y con las reglas de identidad solas (`identity`, 18/18: las 16 de siempre más 2 que confirman que la mensajería está deshabilitada).

## 6. Despliegue y reversión ensayados con estado

En **un mismo emulador**, cambiando las reglas en caliente como haría un despliegue (`test-c4-rollback.sh`):

1. Candidata → humo `--expect messaging`.
2. **Reversión a la identidad sola** → humo `--expect identity`, que ahora comprueba también que la mensajería queda **denegada**.
3. **Reversión a la denegación total** → humo `--expect deny-all`.
4. Los datos **no se pierden**: la conversación y el mensaje de humo siguen en la base de datos.
5. **Nuevo despliegue** de la candidata → humo `--expect messaging`.

Resultado en la CI: ✅ **superado**. Candidata 35/35 → identidad sola 19/19 → denegación total 12/12 → la conversación y su mensaje siguen guardados → nuevo despliegue 35/35.

`smoke-test.sh` admite ahora `--expect messaging` para las pruebas de humo de C5; en C4 solo se ha ejecutado contra el emulador. En las comprobaciones fallidas imprime el motivo del servidor, nunca tokens.

## 7. CI

Ejecución [48255941223](https://github.com/lffelinx-web/Qsym/actions/runs/48255941223) sobre `5e397a6`: **todo en verde**, sin incidencias de XCUITest y sin reintentos de la sonda de diagnóstico.

| Bloque | Resultado |
| --- | --- |
| Pruebas Swift Testing de los paquetes | **218 aprobadas, 0 fallidas** (12 + 30 + 37 + 94 + 6 + 39; 208 en C3). Nuevas: almacenamiento no disponible, transacción viva tras el margen (6), contadores del motor |
| Integración en el emulador | **58 pruebas en 9 suites, 0 fallidas** (54 en C3). Nuevas: transacción viva tras el margen con Firestore real, listeners concurrentes, cambio de identidad en la misma instancia y consumo de operaciones |
| Pruebas de interfaz (XCTest) | **8/8**: `test00` 112,1 s · `test01a`–`e` 49,8 + 16,5 + 29,3 + 20,7 + 6,1 s · `test02` 42,2 s · `test03` 171,6 s (pendiente entregado 7,8 s después de relanzar) |
| Ensayo de reglas aprobadas (despliegue y reversión) | Identidad **18/18** (16 + 2 de mensajería deshabilitada), denegación total 11/11, protecciones del script 16/16 y comprobación de integridad ensayada |
| **C0–C4 (candidata, emulador)** | Huella `8a4c51d9…` ✅ · humo identidad + mensajería **35/35** · C0 **85/85** (lote de tres mensajes con la misma hora → **200**) · batería negativa C4 **81/81** · despliegue y reversión con estado ✅ |
| C1–C3 (regresión) | En verde: 10 aperturas → 1 documento; orden A = B = servidor; 50 sin conexión; 300 acumulados; confirmaciones perdidas y tardías; aislamiento |
| Latencia C2 (emulador) | p95 120 ms de extremo a extremo |
| Herramienta de Windows del certificado, guardrails, dependencias, SDK enlazados y configuración Release | ✅ |

## 8. Incidencias de C4

| # | Incidencia | Causa | Estado |
| --- | --- | --- | --- |
| 1 | No compiló (`d311c4f`): `OutgoingState` no tiene `isPending` | Error en las pruebas nuevas | ✅ `96e1bda` |
| 2 | Dos pruebas de C3 del motor y una nueva fallaron por tiempos | `sleep` fijo de 1,5 s con más pruebas en paralelo; y en la nueva, un error que llega a tiempo cuenta como definitivo ignorado, no como descartado | ✅ Esperas por condición (`8d23cdd`). El estado nunca salió de `sent` |
| 3 | `--expect identity` esperaba 403 en el listado y el emulador devuelve 400 | Rechazo con otro código; nunca devuelve documentos | ✅ Se acepta 403 o 400 sin datos (`36653be`) |
| 4 | `--expect messaging` (48216837598) y la batería C4 (48230658533): **400** en lugar de 200 o 403 en todos los casos que construían JSON con `\"` dentro de `"$( … )"` | **bash 3.2 del runner macOS** deja mal formado ese JSON. En local (bash 5) no se reproducía | ✅ JSON sin `\"` dentro de sustituciones (`36653be`, `0141e82`). Validado en CI con `bash 3.2.57`: 35/35 y 81/81 |
| 4b | El ensayo de reversión se cortaba sin mensaje | Dos particularidades más de bash 3.2 con `set -u`: un `"$@"` vacío cuenta como variable sin definir (`086b643`), y `«$expect»` lee el byte UTF-8 de «»» como parte del nombre (`5e397a6`) | ✅ Superado en CI. **Hallazgo aparte, sin tocar (fuera de C4):** el mismo patrón `«$variable»` existe en mensajes de error de scripts de distribución (`archive.sh`, `check-distribution.sh`, `check-device-archive.sh`, `verify-protections.sh`); solo afecta a rutas de error con bash 3.2. Propuesta: corregirlo antes de la build de C5 |
| 4c | `test00` falló dos veces seguidas en el primer arranque en frío del simulador (48238865963, intentos 1 y 2) | Intento 1: la primera sonda agotó su tiempo («Sin respuesta del servidor») en un runner lento (latencia p95 373 ms). Intento 2: XCUITest registró «Failed to launch», aunque la app arrancó después | ✅ Solo se tolera «Failed to launch» de XCUITest (registrado); la sonda en frío se reintenta **una** vez con el botón de la propia pantalla y después se exige «Servidor accesible · denegado por reglas» (`6e112ab`, `37cc8ce`). En la ejecución final no hizo falta ninguna de las dos |
| 5 | La batería C4 usaba **el mismo ID** para todos los mensajes «nuevos» | `$(next)` se ejecuta en una subshell y el contador no avanzaba. Algunas negativas podían pasar por el motivo equivocado | ✅ Contador en archivo (`037ea11`); 81/81 con IDs únicos |
| 6 | Se versionó por error el registro del emulador local (`firestore-debug.log`) | Ejecución local del emulador | ✅ Retirado e ignorado (`9f4aa14`). Solo tenía datos ficticios del emulador, sin tokens; sigue en el historial de `037ea11` |
| 7 | XCUITest: la primera consulta tras un arranque agota el tiempo de la instantánea | Ver §9 | ⚠️ Bajo vigilancia |

**Herramientas locales (con autorización de LF’AZ):**
- jq por winget.
- Node.js 22 LTS y JDK 21 (Adoptium) en versión portátil, en `%LOCALAPPDATA%\QSymTools`, con SHA-256 verificado y sin permisos de administrador.

Permiten probar las reglas en el emulador en minutos, sin esperar a la CI.

## 9. Bajo vigilancia

| Caso | Historial | Estado |
| --- | --- | --- |
| **XCUITest: «Failed to get matching snapshots»** en la primera consulta tras lanzar la app, y «Failed to launch» en el primer arranque | C3: 1 vez (`test01b`); C4: `test01b` (48206799410), `test01a` (48226594734) y `test00` (48238865963), siempre justo después de un arranque. **0 veces** en la ejecución final | ⚠️ Solo ese error se tolera, y únicamente en la primera consulta tras cada arranque: queda registrado como `EVIDENCIA XCUITest` y se vuelve a exigir que el elemento aparezca. La identidad de `test01a` se comparte antes de relanzar para que no haya fallos en cadena. **Causa no confirmada**; la app podría estar ocupada en el hilo principal durante unos 30 s tras arrancar, y se investigará en C5 con los iPhone |
| **Error 400 aislado** del lote de tres mensajes con la misma hora (C0) | 1 vez en `b97555a`; después, 200 siempre que el paso llegó a ejecutarse | ✅ **200** en todas las ejecuciones de C4 en que el paso llegó a correr (la última, `5e397a6`). ⚠️ Sigue sin explicarse la de `b97555a`; la vigilancia continúa |
| Asignación de runners macOS | Intermitente | ⚠️ Externo |

## 10. Riesgos pendientes

- **Reglas e índices remotos:** no desplegados. La validación del índice compuesto (P6) solo es posible en C5.
- **Autorización experimental:** cualquier identidad puede escribir a otra que exista. Sin Conexiones ni bloqueo.
- **Sin cifrado de extremo a extremo** (§9): solo textos ficticios.
- **Estimación de lecturas de reglas:** se deduce de §8, no se mide. En C5 se compara con *Firebase → Uso*.
- **Hallazgo de C3 (caché del SDK con listeners concurrentes):** la interfaz no depende de él; verificado de nuevo en C4.
- **Cuarentena:** sin pantalla para exportar o limpiar los archivos apartados.
- **Interfaz provisional.**

## 11. Siguiente paso, sujeto a autorización

C5 · Distribución y validación física, según la propuesta
[PROPOSAL-001-C5-PROCEDURE.md](PROPOSAL-001-C5-PROCEDURE.md). **No se ha ejecutado ningún paso.**
