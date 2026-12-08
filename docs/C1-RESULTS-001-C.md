# Resultados de C1 · Conversaciones (Sprint 001-C «First Connection»)

> **Resultado: C1 cumple los 8 criterios de aceptación en el emulador.** C2 no empieza sin
> autorización de LF’AZ.
>
> - Rama: `sprint/001-c-first-connection`. Nada fusionado.
> - CI en verde sobre `a62c81c`: [48017131336](https://github.com/lffelinx-web/Qsym/actions/runs/48017131336). El commit de este informe tiene su propia ejecución.
> - Nada desplegado: las reglas remotas no cambian y no hay índices remotos.
> - Nada distribuido: `APPLE_UPLOAD_ENABLED=false`, Firebase sigue en Spark.
> - **Modelo de autorización experimental:** cualquier identidad puede abrir una conversación con otra que exista. En el futuro, la comunicación privada exigirá una Conexión autorizada.

## 1. Entregables

| Entregable | Dónde |
| --- | --- |
| Contratos validados en C0, trasladados a `QSymMessaging` | `Sources/QSymMessaging/Contracts.swift`: `ConversationRepository`, `MessageRepository`, `OutboxStore`, `MessageCache`, `StoreReceipt`, `MessageCursor`, `ServerTimestamp`, `OutgoingMessage`, `ServerMessage` y `MessagePage` |
| `MessagingStream` con errores tipados | `Sources/QSymMessaging/MessagingStream.swift` |
| `MessagingError` (clasificación única de §6.4) | `Sources/QSymMessaging/MessagingError.swift`. C1 añade `selfConversation` y `participantNotFound`, los dos definitivos |
| `DirectConversationID` y `DirectConversation` | `Sources/QSymMessaging/DirectConversation.swift` |
| `FirestoreConversationRepository`, con transacciones | `Sources/QSymInfrastructure/Firebase/FirestoreConversationRepository.swift` |
| Repositorio en memoria (entorno local y pruebas) | `Sources/QSymInfrastructure/InMemoryConversationRepository.swift` |
| Lista de conversaciones | `ConversationListViewModel` y `ConversationListView`, con acceso «Conversaciones» desde el perfil |
| «Enviar mensaje» desde los resultados de búsqueda | Abre o crea la conversación y muestra `ConversationView`. **Todavía no envía mensajes** |

**Interfaz:** provisional y funcional, con los componentes actuales del sistema de diseño. La dirección visual definitiva la aportará LF’AZ.

**Retirado:** los contratos provisionales (`Repositories.swift`), `InMemoryMessageStore` y `UnavailableMessageStore`, junto con sus pruebas. `QSymEnvironment` expone ahora `conversations`; los mensajes llegarán en C2.

## 2. Cómo funciona la apertura

1. `DirectConversationID.make(me, other)` produce `dm1_<menor>_<mayor>` por bytes ASCII. Con la propia identidad falla con `.selfConversation` sin tocar la red.
2. Una **transacción** de Firestore (`maxAttempts = 5`, §15 P2):
   - lee `conversations/{cid}`; si existe, no escribe nada;
   - si no existe, lee `profiles/{other}`; si no existe, da `.participantNotFound`;
   - si existe, crea `{members, createdBy: me, createdAt: serverTimestamp}`.
3. **Relectura desde el servidor:** devuelve lo que realmente quedó guardado, con la hora confirmada.
4. **Si la creación recibe un 403** (§4.3), relee: si la conversación existe y me incluye, es un éxito; si no, `.notAllowed` definitivo.

**La lista** es un listener sobre `members array-contains <me>`, ordenado por `createdAt` descendente. Cada documento se valida contra el esquema canónico; un documento malformado no se muestra.

## 3. Criterios de aceptación

| Criterio | Evidencia | Resultado |
| --- | --- | --- |
| **10 aperturas concurrentes con el SDK** terminan bien y dejan un único documento | Integración: 10 tareas simultáneas, 5 desde cada cliente aislado → **10 éxitos, 1 documento** (lectura administrativa del emulador), el mismo `cid` y la misma `createdAt` en las 10 | ✅ |
| Identificadores canónicos, independientes del orden | Unitarias: simetría, orden por bytes (`0…9` antes que `A…`) y forma exacta de 37 caracteres; 7 formas no canónicas rechazadas. Integración: A y B obtienen el mismo `cid` | ✅ |
| Denegación de acceso a terceros | Integración: el tercero no puede leer el documento (403), no puede abrirlo suplantando a A (`.notAllowed`), no puede crear A–C en nombre de A (403) y no la ve en su lista. C0: 85/85 en reglas | ✅ |
| Imposible consigo mismo o con identidades inexistentes | Integración: `.selfConversation` sin red; con un QSym ID aleatorio sin perfil, `.participantNotFound` y **0 documentos** | ✅ |
| Recuperación de conversaciones existentes | Integración: la segunda apertura (otro lado y otra instancia del repositorio) devuelve el mismo documento y `createdBy` del primero; la lista la muestra | ✅ |
| Conservación de las identidades | Integración: tras abrir conversaciones, las dos sesiones restauran su identidad y hay exactamente 1 cuenta, 1 perfil y 1 reserva. En remoto no se tocó nada: las identidades de A y B y la de humo siguen intactas | ✅ |
| Regresión completa de identidad y C0 | Ver §4 | ✅ |
| CI aprobada en el último commit | `a62c81c` en verde; el commit del informe se verifica aparte | ✅ |

## 4. Ejecución de CI `a62c81c` (todo en verde)

| Bloque | Resultado |
| --- | --- |
| Pruebas Swift Testing (paquetes e integración) | **188 aprobadas, 0 fallidas**. Incluye 38 nuevas de C1: contratos, `DirectConversationID`, `MessagingStream`, repositorios, ViewModels e integración |
| Integración en el emulador | 41 pruebas en 6 suites, incluidas las 5 nuevas de conversaciones (59 s) |
| Pruebas de interfaz (XCTest) | 2/2. `test01_IdentityPersistsAcrossRealRelaunches` pasó en 158,5 s (§6) |
| Ensayo de reglas aprobadas (despliegue y reversión) | Identidad 16/16, denegación total 11/11 y comprobación de integridad ensayada |
| C0 (borrador en el emulador) | **85/85**, regresión de identidad con el borrador 16/16; la sonda de `AsyncThrowingStream` vuelve a confirmar el límite |
| Herramienta de Windows del certificado | ✅ |
| Guardrails, dependencias, SDK enlazados y configuración Release | ✅ |

**Cambio en la CI:** las pruebas de integración y de interfaz se ejecutan ahora con `firebase.c0-draft.json`, es decir:
- las reglas de identidad aprobadas, **sin cambios** (C0 lo verifica byte a byte);
- más el bloque de mensajería.

El ensayo de las reglas aprobadas (`firebase.json`) sigue ejecutándose aparte.

## 5. Incidencias de C1

| # | Incidencia | Causa | Estado |
| --- | --- | --- | --- |
| 1 | No compiló (`70b4ad5`): falta el argumento `completion` | El SDK no ofrece versión async de `runTransaction(with:block:)` con opciones | ✅ Adaptado con una continuación (`c2cddc3`) |
| 2 | No compilaron las pruebas (`c2cddc3`): «call can throw» dentro de `#expect` | El macro trató `allSatisfy` y `contains(where:)` con key paths como llamadas que pueden lanzar | ✅ Se evalúan fuera del `#expect` (`a62c81c`) |

Las dos se detectaron en la compilación; ninguna prueba falló por comportamiento.

## 6. Fallos intermitentes bajo vigilancia (no se ocultan)

| Caso | Historial | Estado actual |
| --- | --- | --- |
| **Error 400 aislado** del lote de tres mensajes con la misma hora (C0) | 1 vez en `b97555a`; después 200 en `9f238f5`, `c3570af` y `a62c81c` | ⚠️ **Sin reproducir y sin explicar.** El script guarda la respuesta y repite el lote sin reglas si vuelve a ocurrir. La app no envía lotes |
| **`test01_IdentityPersistsAcrossRealRelaunches`** agotó el tiempo una vez | Falló en `8e2df07` (≈189 s, «Timed out while evaluating UI query»); pasó al relanzarlo y en todas las ejecuciones siguientes. En `a62c81c`, **158,5 s** | ⚠️ **Lenta y cerca del límite.** Se propone medir en C2 en qué paso se va el tiempo; no se ha cambiado la prueba |
| La prueba de 10 aperturas concurrentes tarda 41 s | Incluye crear 2 identidades y el arranque en frío de dos clientes | ℹ️ Pasa, pero no consta cuántos reintentos internos hizo el SDK. Se propone instrumentarlo en C3 (§16) |

## 7. Limitaciones pendientes

- **Sin envío de mensajes:** la conversación se abre, pero escribir y recibir llega en C2.
- **Solo en el emulador:** las reglas de `conversations` y `messages` están en borrador y **no se han desplegado**. Una build remota recibiría `.notAllowed` al abrir una conversación; por eso no se distribuye.
- **Índice compuesto:** la lista necesita el índice de `conversations` (members CONTAINS + createdAt DESC). El emulador no lo exige; su validación remota es la precisión P6, en C5.
- **Autorización experimental:** cualquier identidad puede abrir una conversación con otra existente. El futuro modelo de Conexiones no está implementado ni empezado.
- **Spam o abuso:** sin bloqueo ni solicitudes, como recoge la matriz de riesgos de la especificación.
- **Interfaz provisional:** sin dirección visual definitiva, sin vista previa de mensajes en la lista y sin pruebas de interfaz específicas de conversaciones (se cubren con las de ViewModel).
- **Modelos antiguos sin uso:** `Conversation`, `Message` y `DeliveryStatus` de QSymCore y `MessageDraft` siguen en el código. Se sustituyen o retiran en C2, junto con los límites de texto de §5.3.
- **Sin cambios en GitHub:** las etiquetas `first-connection/v*` siguen siendo solo una propuesta.

## 8. Siguiente paso, sujeto a autorización

C2 · Tiempo real, según §10:
- `store` transaccional y `live` con cursor;
- la vista de conversación con mensajes;
- `sent` solo con la hora del servidor.

Sin desplegar, sin distribuir y sin fusionar.
