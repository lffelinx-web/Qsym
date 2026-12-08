# Resultados de C3 · Persistencia y recuperación (Sprint 001-C «First Connection»)

> **Resultado: C3 cumple los 11 criterios de aceptación en el emulador.** C4 no empieza sin
> autorización de LF’AZ.
>
> - Rama: `sprint/001-c-first-connection`. Nada fusionado.
> - CI en verde sobre `9b591b0`: [48179478342](https://github.com/lffelinx-web/Qsym/actions/runs/48179478342). El commit de este informe tiene su propia ejecución.
> - Nada desplegado: ni las reglas remotas ni los índices remotos cambian.
> - Nada distribuido: `APPLE_UPLOAD_ENABLED=false`, Firebase sigue en Spark.
> - Solo se usaron identidades y mensajes ficticios. Las identidades existentes (iPhone 15 Pro, iPhone 11 y la de humo) no se tocaron.
> - Sin QSYK, cifrado experimental, Conexiones, Vínculos ni publicaciones. Interfaz provisional.

## 1. Entregables

| Entregable | Dónde |
| --- | --- |
| Contratos locales con errores tipados | `QSymMessaging/LocalStores.swift`: `OutboxStore`, `MessageCache`, `OutboxEntry`, `LocalStoreError` (`insufficientStorage`, `writeFailed`) y `LocalStoreIssue` (`quarantined`, `foreignSender`). Todas las operaciones son `throws(LocalStoreError)`. Implementaciones en memoria para pruebas y para el entorno local |
| `FileOutboxStore` con persistencia atómica | `QSymInfrastructure/LocalStorage/FileOutboxStore.swift`. Un archivo por mensaje; escritura en `.tmp` + `rename`. Al encolar, **primero se escribe y después se añade a memoria** |
| `FileMessageCache` aislada por identidad | `QSymInfrastructure/LocalStorage/FileMessageCache.swift`. Mensajes confirmados, cursor `syncedThrough` y «hay historial más antiguo» por conversación. La memoria solo cambia si la escritura tuvo éxito |
| Carpeta por identidad | `Application Support/QSym/<QSymID>/` (`LocalMessagingStorage`), excluida de la copia de seguridad y con protección `completeUntilFirstUserAuthentication`. Una identidad nunca abre la carpeta de otra |
| `MessageSyncEngine`: emisor global único | `QSymMessaging/MessageSyncEngine.swift`. Un solo bucle para todos los envíos de la identidad, en orden de escritura y con un `store` en curso como máximo |
| `attemptID`, `RetryPolicy` y confirmaciones tardías | Cada intento tiene su `attemptID`, con un límite de 20 s y un margen de solapamiento de 60 s. Esperas exponenciales con jitter (`RetryPolicy`). Los recibos tardíos se aplican siempre; los errores tardíos de intentos anteriores se descartan |
| Recuperación automática tras desconexiones y relanzamientos | Al crear la sesión de mensajería se reanuda el outbox. Al volver a primer plano (`scenePhase == .active`) se llama a `resumePending()`. Sin red, el motor espera sondeando la red y no gasta intentos |
| Sincronización por páginas desde cursores confirmados | `QSymMessaging/ConversationSynchronizer.swift`: páginas de 200 desde `syncedThrough` y después en vivo. La primera apertura carga los 50 más recientes |
| Historial sin internet | Con la conversación ya abierta antes, se muestra desde la caché propia, con sus pendientes. Nunca desde la caché del SDK |
| Paginación del historial antiguo | `loadOlder()`: páginas de 50 con `page(before:)`. Se guardan en la caché y **no mueven el cursor** |
| Estados de envío en la interfaz provisional | «Enviando…», «Enviado», «No enviado» + «Reintentar»; aviso «Sin conexión, mostrando lo guardado»; «Poniéndose al día»; aviso de almacenamiento; botón «Cargar anteriores» |
| Sesiones de mensajería | `MessagingSession` (identidad, repositorio, outbox, caché y motor) y `MessagingSessions` (registro con una sesión por identidad). `QSymEnvironment.messaging` usa disco con Firebase y memoria en el entorno local |
| Instrumentación del SDK | `FirestoreTransactionMetrics`: transacciones y ejecuciones del cuerpo de `openConversation` y `storeMessage`, es decir, los reintentos internos del SDK |

**Ajustes de modelo:**
- `ServerMessage`, `StoreReceipt`, `MessagingError` y `OutgoingState` son `Codable` para guardarse en disco.
- `MessageTimeline` coloca un mensaje enviado que aún no está en la caché según la hora de su recibo.
- Los antiguos protocolos `OutboxStore` y `MessageCache` de `Contracts.swift` se sustituyen por los de `LocalStores.swift`.

## 2. Cómo funciona

**Enviar (`send`):**
1. Se valida el texto y se crea el `OutgoingMessage` con un ULID nuevo.
2. **Se guarda en el outbox (disco)**. Solo si se guardó aparece «Enviando…». Si no se puede guardar (sin espacio o error de escritura), no aparece, no se envía y el texto se queda en el campo con un aviso.
3. El motor lo envía cuando le toca. Antes de cada intento guarda el nuevo `attemptID`.
4. El resultado se guarda: `sent` con el recibo, `retryable` (se espera según `RetryPolicy` y se reintenta con el **mismo ID**) o `failed` (definitivo; «Reintentar» reutiliza el ID y, tras `idCollision`, genera uno nuevo).

**Tiempo agotado:**
- Si el intento supera los 20 s, el motor **no lanza otro mientras la transacción siga viva**. Espera hasta 60 s a que termine.
- Si llega el recibo, se aplica como tardío. Si la transacción no termina, se marca como abandonada y el siguiente intento reconcilia: `alreadyStored` si el primero llegó a escribirse.
- Un recibo tardío pasa a `sent` incluso desde `failed`. Nada saca a un mensaje de `sent`.

**Recibir (`ConversationSynchronizer`):**
1. Desde el cursor `syncedThrough` se piden páginas de 200 hasta agotar lo pendiente.
2. Cada página se **guarda primero en la caché**. Solo después se mueve el cursor y se retiran del outbox los mensajes propios ya confirmados.
3. Después, `live(after: cursor)`. Si la red cae, se pasa a `offline` y se repite desde el paso 1 al volver.
4. La única función de §16.2 (`FirestoreMessageSchema.emission`) decide qué instantáneas se emiten: solo las del servidor sin escrituras pendientes.

**Datos dañados:** un archivo que no se puede leer se aparta a `quarantine/`. **Nunca se borra**: se informa en la interfaz y los demás se cargan. Los `.tmp` sobrantes de una escritura interrumpida se descartan, porque el original sigue intacto.

## 3. Criterios de aceptación

| # | Criterio | Evidencia | Resultado |
| --- | --- | --- | --- |
| 1 | Persistir cada mensaje antes de mostrarlo como pendiente | ViewModel: «el pendiente aparece solo después de guardarse en el outbox». Integración: «50 guardados antes de mostrarse». Sin espacio: no aparece y el texto se conserva | ✅ |
| 2 | 50 mensajes creados sin conexión, guardados una sola vez | Integración (proxy TCP real): 50 sin red → cierre y relanzamiento con 50 pendientes → **50 documentos, orden = escritura, 50 intentos, 0 `alreadyStored`**. Unitaria del motor: sin red no se intenta; al volver salen los 50 en orden, una sola vez | ✅ |
| 3 | 300 mensajes acumulados durante una desconexión, sin huecos ni duplicados | Integración: **caché = servidor (305), 2 páginas con los 300, sin huecos ni duplicados**, 4 reconexiones. Unitaria: 300 acumulados con la app cerrada | ✅ |
| 4 | Los pendientes sobreviven al cierre y al relanzamiento | Unitarias: outbox con otra instancia sobre la misma carpeta; motor nuevo que reenvía exactamente esos mensajes. Interfaz (`test03`): pendiente sin red → relanzar en línea → **entregado, 3 documentos, sin duplicados** | ✅ |
| 5 | Las confirmaciones tardías nunca devuelven un mensaje de `sent` a pendiente o fallido | Unitarias: recibo tardío tras el tiempo límite y tras `failed` → `sent`; error tardío de un intento anterior descartado; ninguna transición sale de `sent`. Integración: confirmación perdida → reintento `alreadyStored`; tardía (4 s, límite 1 s) → recibo aplicado **sin segunda transacción**, 2 documentos | ✅ |
| 6 | Manejo seguro de transacciones vivas tras un tiempo agotado | Unitaria: con la transacción viva no se lanza otra; el recibo tardío se aplica y nunca hay `failed`. Integración: `timeouts 1 · lateReceipts 1 · overlapWaits 1` | ✅ |
| 7 | El cursor solo avanza con datos confirmados y persistidos | Unitarias: si la caché no puede guardar, el cursor no avanza y, al recuperarse, continúa sin huecos; si el cursor no se puede guardar, no avanza ni en memoria ni en disco; el historial antiguo no mueve el cursor | ✅ |
| 8 | Aislamiento de la caché propia y de la del SDK | Integración: sin red → **0 emisiones de la caché del SDK**, páginas rechazadas, caché propia con 3 mensajes y **otra identidad con 0**. Unitarias: carpetas por identidad; un mensaje de otro remitente en el outbox nunca se envía y se informa (§6.5) | ✅ (ver §7, hallazgo 1) |
| 9 | Prueba obligatoria de instantáneas (§16.2) | «Una única función decide qué instantáneas se emiten» y «el orden de las instantáneas de la caché del SDK no cambia la caché propia ni el cursor» (**60 intercalados** de instantáneas de caché, del servidor y con escrituras pendientes) | ✅ |
| 10 | Escrituras interrumpidas, almacenamiento insuficiente y archivos dañados, sin descartar pendientes en silencio | Unitarias con `FaultyFileIO`: escritura interrumpida al encolar → error y los demás intactos; disco lleno → `insufficientStorage`; archivo dañado → cuarentena, sin borrar, aviso; caché dañada → cuarentena y reconstrucción desde el servidor; cambio de estado que no se puede guardar → se aplica en memoria, se informa y al relanzar solo se reenvía | ✅ |
| 11 | Regresión completa en verde | Ver §5 | ✅ |

## 4. Métricas

**Integración en el emulador, con tiempos separados (seguimiento de C2):**

| Medida | `7ed085f` · 48157886604 | `9779b1b` · 48171929044 | `9b591b0` · 48179478342 |
| --- | --- | --- | --- |
| 50 sin conexión: inicialización (2 identidades, sesiones, conversación) | 6,4 s | 8,3 s | 14,5 s |
| 50 sin conexión: sincronización (vuelta de la red → 50 confirmados) | 26,0 s | 23,1 s | 36,2 s |
| 300 acumulados: envío por el otro cliente | 3,2 s | 3,0 s | 7,6 s |
| 300 acumulados: puesta al día (incluye 2 s sin red) | 4,4 s | 5,7 s | 3,7 s |
| Latencia efectiva C2 (30 mensajes, sin la preparación): p95 extremo a extremo | 58 ms | 75 ms | 87 ms |

La sincronización de los 50 es lenta a propósito: el motor envía de uno en uno, en orden, con transacción y relectura del servidor, a través del proxy TCP. Son entre 0,5 y 0,7 s por mensaje en el emulador, frente a p95 < 0,1 s de la latencia efectiva.

**Reintentos internos del SDK (instrumentación nueva):**

| Ejecución | `openConversation` | `storeMessage` |
| --- | --- | --- |
| 48157886604 | 22 transacciones · 31 ejecuciones del cuerpo (máx. 2) | 91 transacciones · 95 ejecuciones (máx. 4) |
| 48171929044 | 20 transacciones · 29 ejecuciones (máx. 2) | 86 transacciones · 88 ejecuciones (máx. 3) |
| 48179478342 | 22 transacciones · 31 ejecuciones (máx. 2) | 96 transacciones · 100 ejecuciones (máx. 4) |

Una ejecución del cuerpo por encima de 1 es un reintento interno del SDK por contención. Con `maxAttempts = 5` nunca se agotó, y ninguno produjo duplicados.

**Motor en la prueba de confirmaciones:** `attempts 3 · receipts 2 · alreadyStored 1 · retryableFailures 1 · definitiveFailures 0 · timeouts 1 · lateReceipts 1 · discardedLateErrors 0 · overlapWaits 1 · ignoredForeign 0`.

**Interfaz: `test01` dividida en cinco pruebas, con la misma cobertura (seguimiento de C2):**

| Prueba | 48146234472 | 48171929044 | 48179478342 |
| --- | --- | --- | --- |
| `test01a` creación y relanzamiento | 54,7 s | 77,6 s | 54,4 s |
| `test01b` sin conexión y reconexión | 13,9 s | ✘ 93,9 s (§6, 7) | 18,8 s |
| `test01c` búsqueda exacta | 27,2 s | ✘ arrastrada | 31,3 s |
| `test01d` sin resolver y error de configuración | 20,9 s | ✘ arrastrada | 100,4 s (estado sin resolver: 86,9 s) |
| `test01e` icono | 6,0 s | 7,7 s | 7,0 s |
| `test03` historial sin red y pendiente tras relanzar | 98,6 s (entrega en 7,1 s) | 133,9 s (entrega en 11,2 s) | 123,7 s (entrega en 9,7 s) |

Antes, `test01` duraba 181 s en una sola prueba, cerca del límite. Ahora cada parte tiene su propio límite y un fallo deja claro en qué fase ocurrió. La fase más lenta varía según la ejecución, igual que en C2: en 48179478342 fue el «estado sin resolver» de `test01d` (86,9 s, frente a 26,0 s en C2). La prueba pasó, pero la causa no está confirmada, así que queda bajo vigilancia (§7).

## 5. Ejecución de CI `9b591b0` (todo en verde)

| Bloque | Resultado |
| --- | --- |
| Pruebas Swift Testing de los paquetes | **208 aprobadas, 0 fallidas** (12 + 30 + 37 + 85 + 6 + 38). Nuevas en C3: persistencia en archivos (outbox, caché, fallos de E/S, cuarentena), motor de envío, sincronizador, §16.2 y ViewModel con caché y sin red |
| Integración en el emulador | **54 pruebas en 8 suites, 0 fallidas** (50 en C2), incluidas las 4 nuevas de C3: 50 sin conexión con relanzamiento, confirmaciones perdidas y tardías, 300 acumulados y aislamiento |
| Pruebas de interfaz (XCTest) | **8/8**: `test00` (44,9 s), `test01a`–`e` (54,4 + 18,8 + 31,3 + 100,4 + 7,0 s), `test02` (53,4 s) y `test03_OfflineHistoryAndPendingSurviveRelaunch` (123,7 s, nueva) |
| Ensayo de reglas aprobadas (despliegue y reversión) | Identidad 16/16, denegación total 11/11, autoprueba 13/13 y comprobación de integridad ensayada |
| C0 (borrador en el emulador) | **85/85**, incluido el lote de tres mensajes con la misma hora → **200**. Regresión de identidad con el borrador: 16/16 |
| C1 y C2 | Siguen en verde: 10 aperturas → 10 éxitos y 1 documento; orden A = B = servidor con 30 documentos únicos; transacciones paralelas → 1 documento; latencia p95 de 87 ms |
| Herramienta de Windows del certificado, guardrails, dependencias, SDK enlazados y configuración Release | ✅ |

**Capturas nuevas (datos ficticios):**
- `15-historial-sin-conexion`;
- `16-pendiente-sin-conexion`;
- `17-enviado-tras-relanzar`.

Están en el artefacto de capturas de la ejecución.

## 6. Incidencias de C3

| # | Incidencia | Causa | Estado |
| --- | --- | --- | --- |
| 1 | Varias ejecuciones sin runner `macos-26` | Capacidad de GitHub («not acquired») | ✅ Relanzadas automáticamente. Externo al código |
| 2 | No compiló: falta `applyReceipt` y `ConversationID` no encontrado en `ConversationViews` | Error al combinar archivos y un `import QSymCore` ausente | ✅ Corregido (`896c4ef`, `ffa13b0`) |
| 3 | Unitarias del motor: intentos duplicados y `lateReceipts = 0` | La carrera del tiempo límite usaba un grupo de tareas que esperaba a la transacción no cancelable, así que el límite no actuaba | ✅ Carrera con `withCheckedContinuation` + `ResumeOnce`, y `earlyResults` para resultados que llegan justo al límite (`7ed085f`). **Fallo real de la app**, detectado por las pruebas antes de cualquier distribución |
| 4 | ViewModel: la recepción no mostraba los mensajes | La suscripción del sincronizador se perdía la publicación inicial | ✅ `updates()` emite la caché actual al suscribirse, y `loadOlder` la refresca (`7ed085f`). **Fallo real de la app** |
| 5 | Prueba de aislamiento: el inbox «silencioso» recibía mensajes | Con otro listener activo y al día, el SDK sirve instantáneas que no son de caché a un listener nuevo. Es legítimo (§7, hallazgo 1) | ✅ La prueba detiene el inbox receptor antes de cortar la red (`7ed085f`) |
| 6 | `.temporarilyUnavailable` al crear la identidad a través del proxy | Arranque del proxy en el runner | ✅ Reintento de la creación con `restoreSession` en la prueba (`7ed085f`) |
| 7 | ViewModel: la prueba de recepción comprobaba antes de tiempo | La escucha empieza antes de que la publicación de la caché llegue al ViewModel (tareas paralelas) | ✅ La prueba espera la condición (`9779b1b`). Fallo de la prueba, no de la app |
| 8 | `test01b` falló y arrastró a `test01c` y `test01d` | XCUITest: «Timed out while evaluating UI query», sin obtener la instantánea de accesibilidad en 30 s, en un runner lento (`test01a` 77,6 s frente a 54,7 s). XCTest reinició el runner y se perdió la identidad guardada en memoria | ✅ La identidad de `test01a` se guarda en un archivo del runner y ya no se pierde en cadena (`9b591b0`). ⚠️ La espera de XCUITest queda bajo vigilancia (§7) |

## 7. Bajo vigilancia y hallazgos

| Caso | Historial | Estado actual |
| --- | --- | --- |
| **Hallazgo 1: caché del SDK y listeners concurrentes** | Prueba de aislamiento (incidencia 5) | ℹ️ Si un listener sigue activo y al día, el SDK puede entregar datos confirmados del servidor a un listener nuevo aunque la red esté cortada. La app no depende de esto: la interfaz sin red se alimenta solo de la caché propia, y la función de §16.2 sigue sin emitir las instantáneas de caché |
| **Error 400 aislado** del lote de tres mensajes con la misma hora (C0) | 1 vez en `b97555a`; después, 200 en todas las ejecuciones donde llegó a correr el paso de C0. En C3: **200 en `9b591b0`** (48179478342). En 48157886604 y 48171929044 el paso no llegó a ejecutarse | ⚠️ Sin reproducir y sin explicar. Se sigue vigilando. La app no envía lotes |
| **Esperas de XCUITest** (instantáneas de accesibilidad y sesión de automatización) | C2: 50 s en un relanzamiento; C3: un tiempo agotado en `test01b` (48171929044); `test01d` con 86,9 s en la fase sin resolver (48179478342) | ⚠️ Externas a la app; ya no provocan fallos en cadena. Si se repiten, se podría reducir el árbol de accesibilidad del perfil |
| **Asignación de runners macOS** | Varios intentos sin runner | ⚠️ Externo. Retrasa la CI, no cambia los resultados |

## 8. Limitaciones pendientes

- **Interfaz provisional:** estados y avisos funcionales sin diseño definitivo. Pendiente de los diseños de LF’AZ.
- **Solo en el emulador:** las reglas de `conversations` y `messages` y los índices siguen en borrador, **sin desplegar**. Una build remota recibiría `.notAllowed`; por eso no se distribuye. Las pruebas negativas de reglas son de C4.
- **Autorización experimental:** cualquier identidad puede escribir a otra que exista; aún no hay Conexiones ni bloqueo.
- **Caché del SDK:** se mantiene activa, porque el SDK la necesita para sus transacciones, pero la interfaz nunca la lee. Ver hallazgo 1.
- **Sin carpeta disponible:** si `Application Support` no se puede crear, la sesión usa outbox y caché en memoria. La mensajería funciona, pero sin persistencia entre arranques. Solo ocurriría con el dispositivo sin espacio o en estado anómalo, y aún no se muestra un aviso específico.
- **Cuarentena:** los archivos apartados se conservan, pero aún no hay una pantalla para exportarlos ni limpiarlos.
- **Mediciones físicas:** las latencias y la recuperación en el iPhone 15 Pro y el iPhone 11 son de C5.
- **Sin cambios en GitHub:** sin etiquetas ni fusiones.

## 9. Siguiente paso, sujeto a autorización

C4 · Reglas y pruebas negativas, según la especificación vigente. Sin desplegar, sin distribuir y sin fusionar.
