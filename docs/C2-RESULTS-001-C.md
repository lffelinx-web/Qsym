# Resultados de C2 · Mensajería en tiempo real (Sprint 001-C «First Connection»)

> **Resultado: C2 cumple los 11 criterios de aceptación en el emulador.** C3 no empieza sin
> autorización de LF’AZ.
>
> - Rama: `sprint/001-c-first-connection`. Nada fusionado.
> - CI en verde sobre `38b5903`: [48122002489](https://github.com/lffelinx-web/Qsym/actions/runs/48122002489). El commit de este informe tiene su propia ejecución.
> - Nada desplegado: ni las reglas remotas ni los índices remotos cambian.
> - Nada distribuido: `APPLE_UPLOAD_ENABLED=false`, Firebase sigue en Spark.
> - Solo se usaron identidades y mensajes ficticios. Las identidades existentes no se tocaron.
> - **Autorización experimental:** cualquier identidad puede escribir a otra que exista. En el futuro, la comunicación privada exigirá una Conexión autorizada.

## 1. Entregables

| Entregable | Dónde |
| --- | --- |
| `FirestoreMessageRepository` | `Sources/QSymInfrastructure/Firebase/FirestoreMessageRepository.swift` |
| Escritura transaccional e idempotente | `store`: transacción con `maxAttempts = 5`; relectura del servidor para obtener la hora (§2) |
| `MessageID` (ULID de 128 bits): generación y validación | `Sources/QSymMessaging/MessageID.swift`. `ULIDGenerator` monótono con reloj y fuente aleatoria inyectables. Usa `SecRandomCopyBytes` y, si se desborda, espera al milisegundo siguiente (§15 P1) |
| `MessageBody`: límites Unicode y UTF-8 | `Sources/QSymMessaging/MessageBody.swift`. Igualdad y hash **por bytes UTF-8** (§15 P4) |
| Recepción en tiempo real con `MessagingStream` y cursores | `live(in:after:)` y páginas `after` / `before` en el orden `(createdAt, __name__)` |
| Orden canónico y estados | `Sources/QSymMessaging/MessageTimeline.swift`: `MessageTimeline`, `OutgoingState` y `TimelineItem` |
| Repositorio en memoria (entorno local y pruebas) | `Sources/QSymInfrastructure/InMemoryMessageRepository.swift` |
| Vista de conversación y campo de escritura | `ConversationViewModel` (envío en serie, recepción, «Reintentar») y `ConversationView` |
| Modelos antiguos retirados | `Message`, `DeliveryStatus` y `Conversation` de QSymCore, y `MessageDraft` (con sus pruebas). `MessageID` pasa de QSymCore a QSymMessaging, ahora validado |

**Interfaz:** provisional y funcional, con los componentes actuales del sistema de diseño. No anticipa la dirección visual definitiva de LF’AZ.

**Ajustes de contrato:**
- `OutgoingMessage` lleva `MessageBody` en vez de `String`, y `clientCreatedAt`;
- `page(before:)` admite `nil`, que significa «los más recientes» (§6.3, primera apertura).

Las firmas siguen con `throws(MessagingError)` y `MessagingStream`.

## 2. Cómo funciona

**Envío (`store`, §6.1):**
1. Comprobación local: el remitente debe ser uno de los dos miembros del `cid` canónico.
2. Transacción del servidor, que nunca se encola sin conexión:
   - si el ID ya existe con el mismo remitente y los **mismos bytes UTF-8** → `alreadyStored`;
   - si existe con otro contenido → `idCollision`, definitivo;
   - si no existe → se crea con `createdAt = serverTimestamp()`.
3. Relectura con `source: .server` para obtener la hora confirmada. Si falla → `outcomeUnknown`: el reintento con el mismo ID reconcilia.
4. Tiempo límite de 20 s por intento. Si se agota → `outcomeUnknown`.

**Recepción (§6.3):**
- Al abrir: los 50 más recientes del servidor. Después, `live(after:)` desde el último cursor **recibido del servidor**.
- El listener usa `includeMetadataChanges` y **una única función** decide qué hacer con cada instantánea (§16.2):
  - del servidor → se emite;
  - de la caché del SDK → no se emite;
  - con escrituras pendientes → no se emite y se registra.
- Todo se fusiona por ID.

**Estado:**
- Un mensaje propio aparece «Enviando…» y solo pasa a «Enviado» con un `StoreReceipt`, que exige la hora del servidor.
- El eco en vivo de un mensaje propio lo coloca en su posición definitiva, pero **no** lo marca como enviado.
- Nada saca a un mensaje de `sent`. Un recibo tardío se aplica incluso después de `failed`.

**Envío en serie:** un solo `store` en curso por conversación, en el orden de escritura. Un error reintentable detiene la cola para no adelantar mensajes posteriores. «Reintentar» reutiliza el ID; tras `idCollision`, genera uno nuevo.

## 3. Criterios de aceptación

| # | Criterio | Evidencia | Resultado |
| --- | --- | --- | --- |
| 1 | Comunicación bidireccional entre dos clientes independientes | Integración: dos instancias aisladas de Firebase, cada una con su sesión e identidad. A → B y B → A en vivo; los bytes coinciden y la hora del recibo es la misma que ve el otro lado. Interfaz (`test02`): la app envía a una identidad sembrada y recibe su respuesta sin recargar | ✅ |
| 2 | Envíos alternos y simultáneos con orden idéntico | Integración: 10 alternos + 20 simultáneos (10 desde cada lado a la vez) → **el orden de A = el de B = `orderBy(createdAt, __name__)` del servidor**. Unitarias: el mismo conjunto en 100 órdenes de llegada da la misma línea de tiempo, y los empates de hora se resuelven por ID | ✅ |
| 3 | Cero mensajes duplicados | Integración: 30 envíos → **30 documentos y 30 ID únicos** (lectura administrativa). Las páginas y el flujo en vivo repetidos se fusionan por ID. Dos transacciones del mismo mensaje en paralelo → **1 documento** (`stored` + `alreadyStored`, misma hora; §16.1 adelantado) | ✅ |
| 4 | `sent` solo tras la confirmación y la hora del servidor | Integración: cada recibo coincide con la `createdAt` guardada. ViewModel: con el eco en vivo antes del recibo, el mensaje sigue «pendiente»; pasa a «Enviado» solo con el recibo. Interfaz: «Enviado» aparece tras la confirmación | ✅ |
| 5 | Reenvío con el mismo ID y contenido → `alreadyStored` | Integración: segundo envío y envío desde otra instancia del repositorio → `alreadyStored` con la **misma hora**, 1 documento | ✅ |
| 6 | Colisión de ID con contenido diferente rechazada | Integración: otro texto, el mismo texto en NFD frente a NFC y el mismo ID desde el otro miembro → `idCollision`. El documento original no cambia (bytes y remitente) | ✅ |
| 7 | Comparación exacta de bytes UTF-8 | Integración: 8 textos con emoji ZWJ, banderas, NFC/NFD, RTL con controles bidireccionales, saltos y tabuladores, marcas combinantes apiladas y 16 384 bytes exactos → **idénticos byte a byte en vivo y en las páginas**. Unitarias: límites de §10, NFC ≠ NFD en `MessageBody` | ✅ |
| 8 | Terceros sin lectura ni escritura; sin suplantación del remitente | Integración: el tercero recibe `.notAllowed` en las páginas y en vivo, y 403 al leer el documento y al escribir como sí mismo o como A. A, que es miembro, no puede escribir como B. Sin update ni delete. La regla rechaza U+0000, el texto vacío, más de 16 384 bytes y el ID `800…0`. Sigue habiendo 1 documento | ✅ |
| 9 | Latencia p95 ≤ 2 s en el emulador | Integración: 30 mensajes A → B, medidos **aparte de la preparación del entorno** (§4) → p95 de **62 ms** de extremo a extremo | ✅ |
| 10 | Regresión de identidad, C0 y C1 | Ver §5 | ✅ |
| 11 | CI aprobada sobre el último commit | `38b5903` en verde. El commit del informe se verifica aparte | ✅ |

## 4. Métricas

**Latencia en el emulador (30 mensajes A → B, tras dos de calentamiento; no incluye la preparación):**

| Ejecución | Extremo a extremo (store → llegada al listener de B) | `store` (transacción + relectura) | Preparación, medida aparte |
| --- | --- | --- | --- |
| `38b5903` · 48122002489 | p50 33 ms · **p95 62 ms** · máx 63 ms | p50 42 ms · p95 56 ms · máx 70 ms | 3 007 ms |
| `dbc9621` · 48115113976 | p50 54 ms · **p95 151 ms** · máx 187 ms | p50 62 ms · p95 214 ms · máx 221 ms | 522 ms |

- **Preparación:** crear 2 identidades, abrir la conversación y esperar la primera instantánea del servidor.
- **En la interfaz (`test02`):**
  - escribir y ver «Enviado»: 7,3 s, casi todo tecleo de XCUITest;
  - aparición de la respuesta: 1,3 s, sondeo de XCUITest incluido.
- El objetivo de 3 s en los iPhone se mide en C5.

**Duración de `test01` por fases (instrumentación nueva):**

| Fase | `dbc9621` | `38b5903` |
| --- | --- | --- |
| 1a Primer arranque hasta la creación | 6,6 s | 5,9 s |
| 1b Escritura del formulario | 16,7 s | 13,5 s |
| 1c Creación hasta el perfil | 5,0 s | 4,5 s |
| 1d QR y verificación administrativa | 3,7 s | 3,0 s |
| 2 Cierre y relanzamiento | 8,6 s | **64,0 s** |
| 3 Arranque sin conexión | 8,0 s | 13,1 s |
| 4 Vuelta de la conexión | 7,5 s | 9,9 s |
| 5 Búsqueda exacta y sin resultado | **117,8 s** | 27,9 s |
| 6 Estado sin resolver | (no llegó: falló `test02`) | 26,0 s |
| 7–8 Error de configuración e icono | — | 13,0 s |
| **Total** | — | **181,0 s** |

**Dónde se concentra el tiempo.** No está en la app: está en la infraestructura de XCUITest, y cambia de fase de una ejecución a otra.
- **En `dbc9621`, fase 5:** cada comprobación de existencia de `searchResult` tardó unos 30 s en obtener la instantánea de accesibilidad de la app (77 s → 107 s → 138 s → 160 s). La búsqueda en sí respondió.
- **En `38b5903`, fase 2:** «Setting up automation session» tardó 50 s al relanzar la app (del segundo 28 al 78). La app restauró la identidad en 3 s después.

Con 181 s, la prueba queda **cerca de los ≈189 s del fallo anterior**. Propuesta para C3, no aplicada: separar `test01` en pruebas más cortas o reducir los relanzamientos.

## 5. Ejecución de CI `38b5903` (todo en verde)

| Bloque | Resultado |
| --- | --- |
| Pruebas Swift Testing (paquetes e integración) | **235 aprobadas, 0 fallidas** (188 en C1). Nuevas: ULID, `MessageBody`, línea de tiempo, repositorio en memoria, esquema y clasificación de Firestore, ViewModel de envío y recepción, e integración |
| Integración en el emulador | **50 pruebas en 7 suites** (41 en C1), incluidas las 9 nuevas de mensajería (bidireccional, orden, reenvío, transacciones paralelas, colisiones, bytes, terceros, latencia e identidades) |
| Pruebas de interfaz (XCTest) | **3/3**: `test00` (76,4 s), `test01` (181,0 s) y `test02_ConversationSendAndReceive` (53,2 s, nueva) |
| Ensayo de reglas aprobadas (despliegue y reversión) | Identidad 16/16, denegación total 11/11 y comprobación de integridad ensayada |
| C0 (borrador en el emulador) | **85/85**. Regresión de identidad con el borrador: 16/16 |
| C1 | Las 5 pruebas de conversaciones siguen en verde (10 aperturas → 10 éxitos, 1 documento) |
| Herramienta de Windows del certificado, guardrails, dependencias, SDK enlazados y configuración Release | ✅ |

**Capturas nuevas (datos ficticios):**
- `12-conversacion-vacia`;
- `13-mensaje-enviado`;
- `14-mensaje-recibido`.

Están en el artefacto `qsym-capturas-48122002489-1`.

## 6. Incidencias de C2

| # | Incidencia | Causa | Estado |
| --- | --- | --- | --- |
| 1 | La CI de `cd351df` no llegó a ejecutarse (dos intentos cancelados) | GitHub no asignó un runner `macos-26` («not acquired… capacity constraints») | ✅ Tercer intento ejecutado. No tiene que ver con el código |
| 2 | No compiló (`cd351df`): `'ServerTimestamp' is ambiguous` | FirebaseFirestore tiene un property wrapper con el mismo nombre | ✅ Se califica como `QSymMessaging.ServerTimestamp` donde se importa Firestore (`dbc9621`) |
| 3 | `test02` falló (`dbc9621`): no encontraba `messageField` | La pantalla era correcta (captura `12-conversacion-vacia`), pero el `accessibilityIdentifier` de los contenedores ocultaba los de sus elementos a XCUITest | ✅ Se retiraron esos identificadores (`38b5903`) |

Ninguna prueba de integración ni unitaria falló por comportamiento. La 3 fue un fallo de la prueba, no de la app.

## 7. Fallos intermitentes bajo vigilancia (no se ocultan)

| Caso | Historial | Estado actual |
| --- | --- | --- |
| **Error 400 aislado** del lote de tres mensajes con la misma hora (C0) | 1 vez en `b97555a`. Después, 200 en todas: `9f238f5`, `c3570af`, `a62c81c`, `fb984dc` y `38b5903` (en `dbc9621` el paso de C0 no llegó a ejecutarse) | ⚠️ **Sin reproducir y sin explicar.** El script sigue guardando la respuesta y repite el lote como administrador si vuelve a ocurrir. La app no envía lotes |
| **`test01`**: duración alta y variable | 189 s (fallo, `8e2df07`), 158,5 s, 109,5 s; ahora 181 s | ⚠️ **Localizado (§4):** esperas de XCUITest (instantáneas de accesibilidad y arranque de la sesión de automatización), no de la app. Sigue cerca del límite |
| **Asignación de runners macOS** | 2 intentos sin runner en `cd351df` | ⚠️ Externo. Si se repite, retrasa la CI pero no cambia los resultados |
| Latencia en el emulador | p95 de 151 ms y de 62 ms en dos ejecuciones | ℹ️ Variación del runner, muy por debajo de 2 s |

## 8. Limitaciones pendientes

- **Sin persistencia local (C3):**
  - los pendientes viven en memoria: cerrar la app con mensajes «Enviando…» los pierde;
  - no hay outbox, caché propia ni reintento automático; «Reintentar» es manual;
  - el envío en serie es por conversación, no global;
  - la puesta al día tras reconectar usa `live(after: cursor)` sin páginas intermedias.
- **Historial antiguo:** al abrir solo se cargan los 50 más recientes; desplazarse hacia atrás (`page(before:)`) aún no está en la interfaz.
- **Sin red al abrir:** la conversación no muestra nada. La caché propia llega en C3.
- **Solo en el emulador:** las reglas de `conversations` y `messages` siguen en borrador, **sin desplegar**. Una build remota recibiría `.notAllowed`; por eso no se distribuye.
- **Índices:** las consultas de mensajes usan índices simples, que no requieren configuración. El índice compuesto de la lista y la exención de `body` están en borrador. Su validación remota es P6, en C5.
- **Latencia en iPhone (≤ 3 s):** sin medir; es de C5.
- **Autorización experimental:** sin Conexiones, bloqueo ni solicitudes. No se implementaron Conexiones, Vínculos, QSYK, publicaciones ni criptografía experimental.
- **Interfaz provisional:** sin vista previa del último mensaje en la lista, sin indicadores de lectura y sin agrupación por fecha.
- **Sin cambios en GitHub:** las etiquetas `first-connection/v*` siguen siendo solo una propuesta.

## 9. Siguiente paso, sujeto a autorización

C3 · Persistencia y recuperación, según §10, §15 P2–P3 y §16:
- outbox y caché propia por identidad;
- motor de envío único con `attemptID`;
- puesta al día por páginas;
- historial sin red.

Además, la prueba obligatoria de instantáneas de §16.2, más allá de la función única ya incluida.

Sin desplegar, sin distribuir y sin fusionar.
