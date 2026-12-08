# Especificación técnica · Sprint 001-C «First Connection»

> **Estado: PROPUESTA PARA REVISIÓN.** No se ha implementado nada.
> - **Restricciones:** Firebase en Spark y sin facturación; reglas remotas sin cambios; sin QSYK ni criptografía experimental; sin tocar otras apps; sin datos ni conversaciones reales.
> - **Autorizaciones aparte:** cada distribución, cada despliegue de reglas y cada fusión.

**Objetivo:** una comunicación real, estable y verificable entre el iPhone 15 Pro y el iPhone 11:
conversación individual entre dos identidades QSym, con mensajes de texto en tiempo real que
sobreviven a cortes de red, cierres de la app y reinicios, sin duplicados ni pérdidas.

**Fuera de alcance en 001-C:**
- **Contenido y formato:** grupos, multimedia, edición y borrado de mensajes, reacciones.
- **Avisos al usuario:** confirmaciones de lectura, notificaciones push y envío en segundo plano. El tiempo real funciona con la app en primer plano.
- **Seguridad y control:** cifrado de extremo a extremo, bloqueo de contactos y moderación.

## 1. Principios

1. **El dominio no conoce Firebase.**
   - Los modelos, los contratos y el motor de sincronización viven en `QSymCore` y `QSymMessaging`.
   - Firestore solo aparece en `QSymInfrastructure`, y la CI lo vigila con `check-guardrails.sh`.
2. **Identificadores propios, no del proveedor.**
   - Las conversaciones y los mensajes usan ID generados por QSym (§2).
   - Los participantes son **QSym ID** públicos, nunca UID de Firebase.
   - Un backend propio de LF’AZ podrá usar los mismos ID sin migrarlos.
3. **El servidor es la autoridad del orden y de la pertenencia.**
   - El orden lo fija la hora del servidor.
   - La pertenencia a la conversación la comprueban las reglas.
   - El cliente nunca confía en su reloj para ordenar.
4. **Idempotencia por diseño.** Reenviar un mensaje nunca lo duplica: su ID es la clave del documento y las reglas prohíben sobrescribirlo.
5. **Contratos asíncronos con `AsyncSequence`.** Ningún tipo de un SDK cruza la frontera de Infrastructure. Así se cumple ARCHITECTURE.md, «Contratos».

## 2. Modelo de dominio

| Concepto | Tipo (módulo) | Regla |
| --- | --- | --- |
| Participante | `QSymID` (Identity) | El de `IdentityProfile`. `UserID` del Core se construye a partir de él |
| Conversación directa | `ConversationID` (Core) | **Determinista**: `dm1_<menor>_<mayor>` con los dos QSym ID en orden lexicográfico (37 caracteres). Función pura `DirectConversationID.make(_:_:)`. Falla si los dos ID son iguales |
| Mensaje | `MessageID` (Core) | **ULID** de 26 caracteres Crockford Base32: 48 bits de milisegundos y 80 bits de `SecRandomCopyBytes`. Lo genera el emisor una sola vez; es a la vez la clave de idempotencia y el desempate del orden |
| Texto | `MessageDraft` (Messaging) | Ya existe: se recorta y debe tener entre 1 y 4 096 caracteres. El servidor añade un límite de 16 KiB en UTF-8 |
| Estado | `DeliveryStatus` (Core) | En 001-C se usan `pending`, `sent` y `failed`. `delivered` y `read` quedan para más adelante |
| Marcas de tiempo | `Message` | `clientCreatedAt`: reloj del emisor, solo para mostrar mientras está pendiente. `serverCreatedAt`: autoridad del orden |

**Orden de una conversación:** `(serverCreatedAt ?? clientCreatedAt, id)`. Un mensaje pendiente se
muestra al final, con su hora local, hasta que el servidor lo confirma.

## 3. Interfaces (Swift 6, `Sendable`, sin tipos de Firebase)

```swift
// QSymMessaging — contratos
public protocol ConversationRepository: Sendable {
    /// Crea la conversación directa si no existe; si ya existe, la devuelve. Idempotente.
    func openDirectConversation(me: QSymID, with other: QSymID) async throws -> Conversation
    /// Conversaciones del usuario, en vivo (orden: creación descendente en 001-C).
    func conversations(of me: QSymID) -> AsyncThrowingStream<[Conversation], Error>
}

public protocol MessageRepository: Sendable {
    /// Ventana de los últimos `limit` mensajes, en vivo. Cada elemento es el estado completo.
    func messages(in id: ConversationID, limit: Int) -> AsyncThrowingStream<[Message], Error>
    /// Escribe el mensaje con su ID. Idempotente: si ya existe con el mismo contenido → .alreadyStored.
    func store(_ message: OutgoingMessage) async throws -> StoreOutcome   // .stored | .alreadyStored
}

public protocol OutboxStore: Sendable {               // cola local persistente (C3)
    func enqueue(_ message: OutgoingMessage) async throws
    func pending(in id: ConversationID?) async throws -> [OutgoingMessage]   // FIFO por conversación
    func markSent(_ id: MessageID, serverCreatedAt: Date) async throws
    func markFailed(_ id: MessageID, reason: SendFailure) async throws
}

public protocol MessageCache: Sendable {              // historial local para abrir sin red (C3)
    func load(_ id: ConversationID, limit: Int) async throws -> [Message]
    func merge(_ messages: [Message], into id: ConversationID) async throws   // deduplica por MessageID
}

// QSymMessaging — dominio (actor). Orquesta: borrador → outbox → repositorio → caché.
public actor MessageSyncEngine {
    public init(repository: MessageRepository, outbox: OutboxStore, cache: MessageCache,
                connectivity: ConnectivityChecking, retry: RetryPolicy, ids: MessageIDGenerating, clock: Clock)
    public func send(_ draft: MessageDraft, in id: ConversationID, from me: QSymID) async throws -> Message  // devuelve .pending al instante
    public func flush() async                          // al reconectar y al volver a primer plano
    public func timeline(_ id: ConversationID) -> AsyncStream<[Message]>   // caché + servidor + pendientes
}
```

| Implementación (Infrastructure) | Notas |
| --- | --- |
| `FirestoreConversationRepository` | Crea con `create` condicionado y lista con `whereField("members", arrayContains:)` |
| `FirestoreMessageRepository` | `setData` sobre `messages/{id}`. Escucha con `order(by: "createdAt").limit(toLast:)` y `includeMetadataChanges` |
| `FileOutboxStore`, `FileMessageCache` | JSON por conversación en *Application Support*. Escritura atómica. Protección `completeUntilFirstUserAuthentication`. Sin dependencias nuevas |
| `InMemory…` | Dobles de prueba para las pruebas unitarias del motor |

Los contratos actuales (`conversations(for:)`, `messages(in:)`, `send`) se **sustituyen** por estos.
Hoy solo los usan los dobles locales.

## 4. Modelo de datos en Firestore

```
conversations/{cid}                      cid = dm1_<qA>_<qB>, qA < qB
  members:   [qA, qB]                    QSym ID públicos, ordenados
  createdBy: qX                          uno de los dos
  createdAt: timestamp                   = request.time
conversations/{cid}/messages/{mid}       mid = ULID del emisor
  senderId:        qX                    miembro; debe ser el QSym ID de la sesión
  body:            string                1–4 096 caracteres; ≤ 16 KiB UTF-8
  clientCreatedAt: timestamp             reloj del emisor (informativo)
  createdAt:       timestamp             = request.time (orden)
```

- **Sin UID de Firebase** en ninguna conversación. La pertenencia se resuelve con la asociación privada `accounts/{uid}` que ya existe.
- **Sin `lastMessageAt` en 001-C:** costaría una segunda escritura por mensaje y una regla de actualización. La lista se ordena por creación; se reconsiderará en 001-D.
- **Identidad intacta:** las colecciones `accounts`, `profiles` y `usernames` y sus reglas no cambian.

## 5. Reglas de Firestore (borrador para C4; solo emulador hasta autorizar su despliegue)

Se **añaden** antes de la denegación final de `firebase/firestore.rules`:

```
function myQsymId() { return get(accountPath(request.auth.uid)).data.qsymId; }
function hasIdentity() { return signedIn() && exists(accountPath(request.auth.uid)); }
function convPath(cid) { return /databases/$(database)/documents/conversations/$(cid); }
function isMember(cid) { return hasIdentity() && myQsymId() in get(convPath(cid)).data.members; }
function validMessageId(id) { return id is string && id.matches('^[0-9A-HJKMNP-TV-Z]{26}$'); }

match /conversations/{cid} {
  allow get:  if isMember(cid);
  allow list: if hasIdentity() && myQsymId() in resource.data.members;   // exige array-contains del propio ID
  allow create: if hasIdentity()
    && request.resource.data.keys().hasOnly(['members', 'createdBy', 'createdAt'])
    && request.resource.data.keys().hasAll(['members', 'createdBy', 'createdAt'])
    && request.resource.data.members is list && request.resource.data.members.size() == 2
    && validQSymId(request.resource.data.members[0]) && validQSymId(request.resource.data.members[1])
    && request.resource.data.members[0] < request.resource.data.members[1]          // ordenados, distintos
    && cid == 'dm1_' + request.resource.data.members[0] + '_' + request.resource.data.members[1]
    && request.resource.data.createdBy == myQsymId()
    && myQsymId() in request.resource.data.members
    && exists(profilePath(request.resource.data.members[0]))
    && exists(profilePath(request.resource.data.members[1]))
    && request.resource.data.createdAt == request.time;
  // Sin update ni delete.

  match /messages/{mid} {
    allow get, list: if isMember(cid);
    allow create: if isMember(cid)
      && validMessageId(mid)
      && request.resource.data.keys().hasOnly(['senderId', 'body', 'clientCreatedAt', 'createdAt'])
      && request.resource.data.keys().hasAll(['senderId', 'body', 'clientCreatedAt', 'createdAt'])
      && request.resource.data.senderId == myQsymId()
      && request.resource.data.body is string
      && request.resource.data.body.size() >= 1 && request.resource.data.body.size() <= 4096
      && request.resource.data.body.toUtf8().size() <= 16384
      && request.resource.data.clientCreatedAt is timestamp
      && request.resource.data.createdAt == request.time;
    // Sin update ni delete: un reenvío del mismo ID es un update → denegado (base de la idempotencia).
  }
}
```

**Por verificar en el emulador durante C4:**
- comparación lexicográfica `<` entre cadenas en las reglas;
- concatenación en la comparación del `cid`;
- la consulta `array-contains` frente a una regla `list` que usa `get()`.

Si alguna no funciona, la alternativa equivalente es validar `cid` con `matches()` y el orden con
`members[0] != members[1]` más la comprobación del `cid` construido.

**Cambio de huella:**
- Las reglas nuevas tendrán otra huella SHA-256, que habrá que aprobar.
- La reversión sigue siendo `firestore.rules.deny-all`.
- Las reglas de identidad actuales (`e5bd7ff5…c35d`) son la vuelta atrás intermedia: identidad sin mensajería.

## 6. Estrategia de sincronización

**Envío** (siempre por el motor, nunca directo desde la vista):
1. `send` genera un ULID, crea el `Message` en estado `.pending`, lo guarda en el **outbox**, que es persistente y escribe en disco antes de seguir, y lo muestra.
2. Si hay red, el motor procesa la cola **en orden FIFO por conversación**. Hasta que el servidor confirma un mensaje no envía el siguiente, así que el orden de confirmación es el orden de envío.
3. `store` termina cuando el servidor confirma la escritura, con un límite de 15 s. Si se agota el tiempo, el mensaje sigue en `.pending` y se reintenta con `RetryPolicy`, que ya existe (espera exponencial con variación aleatoria).
4. **Si se pierde la confirmación**, el reintento del mismo ID es un *update* y las reglas lo deniegan (403). El motor lo trata así:
   - lee `messages/{id}` del servidor;
   - si existe con el mismo `senderId` y `body`, el mensaje pasa a `.sent`, sin duplicado;
   - si no existe, reintenta;
   - si existe con otro contenido (prácticamente imposible con 80 bits aleatorios), pasa a `.failed`.
5. **Errores definitivos** (validación, conversación inexistente, 403 sin documento): `.failed`, con la acción «Reintentar» y sin bucles.

**Recepción:**
- Un listener por conversación abierta: `order(by: createdAt).limit(toLast: 100)`.
- Los cambios se **fusionan por ID** en la caché local, así que las entregas repetidas del listener no duplican nada.
- Un documento con `hasPendingWrites` es eco local del propio envío: no cambia el estado del outbox.

**Reconexión y ciclo de vida:**
- `ConnectivityChecking` (NWPathMonitor), al volver a primer plano y al recuperar la red, llama a `flush()`.
- Firestore reanuda sus listeners solo. Al abrir la app sin red, se muestra la caché.
- **Persistencia de Firestore:**
  - la caché persistente del SDK puede quedarse activa como optimización, pero **no es la fuente de verdad**: lo son el outbox y la caché propios, que el SDK no ve;
  - las escrituras que el SDK guarde por su cuenta no pueden duplicar un mensaje, porque el ID es fijo.
- **Al cerrar la app con mensajes pendientes:** al reabrirla, el outbox los reenvía en orden y la idempotencia evita los duplicados.

## 7. Costos operativos estimados (Spark: 0 €)

| Cuota diaria de Spark (Firestore) | Límite |
| --- | --- |
| Lecturas de documentos | 50 000 |
| Escrituras | 20 000 |
| Borrados | 20 000 |
| Almacenamiento | 1 GiB en total |
| Transferencia de salida | 10 GiB al mes |

**Coste por operación:**
- **Enviar un mensaje:**
  - 1 escritura;
  - unas 2 lecturas en las reglas (`accounts/{uid}` y la conversación; las lecturas repetidas al mismo documento dentro de una petición cuentan una vez);
  - 1 lectura por cada listener que lo recibe (2 con los dos iPhone abiertos).
  - En total, **1 escritura y unas 4 lecturas**.
- **Abrir una conversación:** hasta 100 lecturas (la ventana) más 1–2 de las reglas.
- **Reconexión:** si un listener estuvo desconectado más de 30 minutos, Firestore vuelve a cobrar la ventana completa.

**Escenario de prueba intensivo** (2 iPhone, 300 mensajes al día y 40 aperturas de conversación):

| Recurso | Uso diario | % de la cuota |
| --- | --- | --- |
| Escrituras | ~300 | 1,5 % |
| Lecturas | 300 × 4 + 40 × 102 ≈ **5 300** | 10,6 % |
| Almacenamiento | ~0,5 KB por mensaje → ~150 KB | despreciable |

Si una cuota diaria se agota, Spark **rechaza** las operaciones hasta el reinicio de la cuota y
**no cobra nada**. Esas operaciones se verán como `.pending` y se reenviarán después.

**Vigilancia:** las pruebas de C5 anotan el uso en *Firebase → Uso y facturación* antes y después.

## 8. Seguridad y privacidad en 001-C

- **Los mensajes viajan cifrados (TLS) y Google los guarda cifrados, pero no son de extremo a extremo.** Quien administre `lfaz-qsym-dev` puede leerlos. Por eso **solo se usan textos ficticios**. El cifrado de extremo a extremo llegará con bibliotecas auditadas en un sprint propio, sin QSYK ni criptografía experimental.
- **Aislamiento:**
  - solo los miembros leen una conversación y sus mensajes;
  - nadie puede escribir como otro remitente;
  - los mensajes son inmutables;
  - sin un `array-contains` del propio QSym ID no se pueden listar las conversaciones ajenas.
- **Sin UID de Firebase** en los datos de mensajería; los registros y los informes nunca incluyen el texto de los mensajes.
- **Riesgo aceptado para la fase interna:** cualquier identidad que conozca un QSym ID puede abrirle una conversación. Las solicitudes de contacto y el bloqueo quedan para más adelante.

## 9. Etapas y criterios de aceptación

Cada etapa termina con CI en verde (unitarias, emulador y reglas) y un informe. **C5 requiere
autorizaciones aparte** para desplegar reglas y para distribuir.

### C1 · Creación e identificación única de conversaciones
- **Entregables:**
  - `DirectConversationID`;
  - los contratos y `FirestoreConversationRepository`;
  - las reglas de `conversations`;
  - en la interfaz, «Enviar mensaje» desde el resultado de la búsqueda o desde el perfil, y la lista de conversaciones.
- **Criterios:**
  - el mismo par de identidades da el mismo `cid` desde los dos lados (prueba de simetría);
  - **dos iPhone que abren a la vez la misma conversación terminan con 1 documento** (emulador: creaciones concurrentes → 1 `create` gana y el otro lee la existente);
  - no se puede crear una conversación consigo mismo, con un QSym ID sin perfil, como un tercero ni con miembros desordenados o un `cid` falso;
  - la lista muestra solo las conversaciones propias.

### C2 · Envío y recepción de texto en tiempo real
- **Entregables:**
  - `FirestoreMessageRepository`;
  - la primera versión de `MessageSyncEngine`, sin persistencia;
  - la vista de conversación, con estados «Enviando…», «Enviado» y «No enviado».
- **Criterios:**
  - un mensaje aparece en el otro cliente en **≤ 2 s (p95) en el emulador** y ≤ 3 s en los iPhone con buena red;
  - el orden es idéntico en los dos lados con envíos alternos y simultáneos;
  - los límites de 1–4 096 caracteres se respetan en el cliente y en el servidor;
  - los emoji y los textos multilínea llegan intactos.

### C3 · Persistencia, cola local, reconexión e idempotencia
- **Entregables:** `FileOutboxStore`, `FileMessageCache`, `flush` al reconectar o volver a primer plano y la recuperación tras perder la confirmación.
- **Criterios** (pruebas automáticas con fallos inyectados):
  - 10 mensajes escritos sin red se entregan al reconectar, **en orden y una sola vez**;
  - al cerrar la app con mensajes pendientes, se reenvían al reabrir, una sola vez;
  - confirmación perdida (el servidor escribe y el cliente no se entera): el reintento acaba en `.sent` sin duplicar;
  - el historial se abre sin red desde la caché;
  - una entrega repetida del listener no duplica nada.

### C4 · Reglas, aislamiento y pruebas negativas
- **Entregables:** reglas finales y su huella; la batería del emulador; la ampliación de `smoke-test.sh` para mensajería; el plan de despliegue y reversión.
- **Criterios:** en el emulador, todas estas operaciones se deniegan:
  - leer, listar o escribir siendo ajeno a la conversación;
  - suplantar `senderId`;
  - actualizar o borrar un mensaje o una conversación;
  - un `mid` inválido;
  - campos de más o de menos;
  - un `createdAt` del cliente;
  - un cuerpo vacío o de más de 4 096 caracteres;
  - una conversación con un `cid` incoherente;
  - listar sin `array-contains` del propio ID.

  Además:
  - **regresión de identidad:** las 12 comprobaciones de P2 siguen pasando con las reglas nuevas;
  - la reversión a denegación total está ensayada.

### C5 · Distribución interna y validación física
- **Requiere autorización de LF’AZ para:**
  - desplegar las reglas nuevas (consola, mismo procedimiento que P1);
  - las pruebas de humo de mensajería;
  - la build `0.2.0 (N)` por el procedimiento de firma de referencia.
- **Protocolo físico** con `@lfaz_prueba_a` y `@lfaz_prueba_b`:
  1. conversación A↔B;
  2. 20 mensajes alternos y una ráfaga simultánea;
  3. A por 4G y B por Wi-Fi;
  4. modo avión con 5 mensajes en cola;
  5. cerrar la app con mensajes pendientes;
  6. reiniciar los dos iPhone;
  7. emoji y textos largos;
  8. comprobación del uso de cuota.
- **Criterios:**
  - cero duplicados;
  - cero pérdidas;
  - el mismo orden en los dos iPhone;
  - la recuperación de la cola tras el corte, el cierre y el reinicio;
  - integridad de las conversaciones comprobada en solo lectura (ampliación de `Test-QSymIdentityIntegrity.ps1`).

## 10. Sustitución futura por infraestructura de LF’AZ

| Pieza | Por qué es portable |
| --- | --- |
| `ConversationID` y `MessageID` | Los genera QSym y no dependen del proveedor. Un servidor propio usa las mismas claves |
| Contratos de §3 | Sin tipos de Firebase. Basta con otra implementación de `ConversationRepository` y `MessageRepository` (por ejemplo, WebSocket o HTTP) |
| Reglas | Son una especificación de autorización que se puede verificar. Se trasladan como comprobaciones del servidor, con las mismas pruebas negativas |
| Outbox, caché e idempotencia | Están en el dominio y el cliente; sirven igual con otro transporte |
| Orden por hora del servidor | Lo exige cualquier backend: es un requisito del contrato, no de Firestore |

## 11. Decisiones que se piden a LF’AZ

1. Aceptar mensajes **sin cifrado de extremo a extremo** en 001-C, solo con datos ficticios.
2. Aceptar el **tiempo real solo en primer plano**, sin push ni envío en segundo plano.
3. Aceptar que **cualquier identidad que conozca un QSym ID** pueda abrir una conversación (fase interna).
4. Versión de la primera build con mensajería: **0.2.0**.
5. Conservar los mensajes de prueba; no se borran sin autorización.
6. Trabajar en una rama nueva `sprint/001-c-first-connection`, que parte de `main` cuando se fusione el PR #2, con una revisión por etapa (C1→C5).
