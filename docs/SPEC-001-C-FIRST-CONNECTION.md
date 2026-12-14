# Especificación técnica · QSym 0.2.0 «First Connection» (Sprint 001-C)

> **Estado: REVISIÓN 3 (+ §16, observaciones para C3).** La revisión 2 recibió dictamen técnico favorable de LF’AZ (2026-12-07); esta
> revisión incorpora sus 7 precisiones (§15). No se ha implementado nada. C0 se prepara después de
> integrar Identity Preview en `main`; C1 no empieza sin autorización.
>
> **Requieren autorización aparte:** cada despliegue de reglas o índices, cada distribución, cada
> fusión y cualquier cambio en GitHub.

## 0. Alcance

**Incluido en 0.2.0:**
- conversaciones individuales entre dos identidades QSym;
- texto ficticio en tiempo real con la app en primer plano;
- persistencia local y recuperación tras una desconexión.

**Excluido:**
- **Contenido y conversaciones:** grupos, multimedia, edición, borrado y reacciones.
- **Avisos y entrega:** confirmaciones de lectura, notificaciones push y envío en segundo plano.
- **Seguridad:** cifrado de extremo a extremo, QSYK y criptografía experimental.
- **Contactos:** bloqueo y solicitudes de contacto.
- **Perfil** (línea de producto aparte): refinamiento visual del registro, foto de perfil, descripción y modos de privacidad.

**Restricciones:**
- Firebase en Spark, sin facturación.
- Reglas remotas sin cambios hasta C5, y entonces solo con autorización.
- Ningún dato personal ni conversación real.

## 1. Principios

1. **El dominio no conoce Firebase.** Los modelos, los contratos y el motor de sincronización viven en `QSymCore` y `QSymMessaging`. Firestore solo aparece en `QSymInfrastructure` (lo vigila `check-guardrails.sh`).
2. **Identificadores de QSym, no del proveedor.**
   - Las conversaciones y los mensajes llevan ID generados por QSym.
   - Los participantes son QSym ID públicos, nunca UID de Firebase.
3. **El servidor es la autoridad.**
   - Un mensaje solo pasa a `sent` cuando el servidor lo ha confirmado y se conoce su `createdAt`.
   - El orden lo fijan el servidor y el ID, nunca el reloj del dispositivo.
4. **Un único dueño de los mensajes sin enviar: el outbox de QSym.** Firestore nunca guarda escrituras pendientes de mensajería (§6.1).
5. **Contratos asíncronos sin tipos de SDK**, que se puedan sustituir por un backend propio de LF’AZ (§11).

## 2. Modelo de dominio

| Concepto | Tipo | Regla |
| --- | --- | --- |
| Participante | `QSymID` | 16 caracteres Crockford Base32 en mayúsculas, el ID de la identidad |
| Conversación directa | `ConversationID` | **Canónica**: `dm1_<menor>_<mayor>`, con los dos QSym ID ordenados por bytes ASCII. Función pura `DirectConversationID.make(_:_:)`. Falla con dos ID iguales. Mide 37 caracteres |
| Mensaje | `MessageID` | **ULID monótono** de 26 caracteres Crockford en mayúsculas: 48 bits de milisegundos y 80 bits de `SecRandomCopyBytes`. Dentro del mismo milisegundo, la parte aleatoria se incrementa. Lo genera el emisor una sola vez. Validación completa de 128 bits en §15 (P1) |
| Texto | `MessageBody` | Lo que escribe el usuario, recortado en los extremos. Admite saltos de línea, emoji y controles bidireccionales (necesarios para escritura RTL). Prohíbe U+0000. Límites en §5.3 |
| Hora del servidor | `ServerTimestamp` | Solo existe tras confirmarse. Es la que ordena |
| Estado | `OutgoingState` | `pending` → `sent` (terminal). `pending` → `failed` → (`Reintentar`) → `pending`. **Nunca** se vuelve de `sent` a otro estado |

**Orden canónico de una línea de tiempo:**
1. Primero los mensajes confirmados, por `(serverCreatedAt, messageID)` ascendente.
2. Después los pendientes, por `(clientCreatedAt, messageID)`.

El servidor usa la misma clave, `orderBy(createdAt).orderBy(__name__)`, donde `__name__` es el
`messageID`. El resultado es **determinista** en los dos dispositivos.

## 3. Interfaces (Swift 6, `Sendable`, sin tipos de Firebase)

```swift
public protocol ConversationRepository: Sendable {
    /// Devuelve la conversación A–B; la crea si no existe. Idempotente y segura ante creaciones concurrentes (§4.3).
    func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> Conversation
    func conversations(of me: QSymID) -> AsyncThrowingStream<[Conversation], MessagingError>
}

public struct MessageCursor: Hashable, Sendable, Codable {   // posición exacta en el orden del servidor
    public let serverCreatedAt: ServerTimestamp
    public let messageID: MessageID
}

public struct StoreReceipt: Sendable {
    public enum Outcome: Sendable { case stored, alreadyStored }
    public let outcome: Outcome
    public let serverCreatedAt: ServerTimestamp            // obligatoria: sin ella no hay recibo
}

public protocol MessageRepository: Sendable {
    /// Escribe el mensaje con una TRANSACCIÓN del servidor (nunca se encola sin conexión) y devuelve
    /// la hora confirmada. Si ya existe con el mismo contenido → .alreadyStored con su hora.
    func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt
    /// Página hacia delante, estrictamente después del cursor (nil = desde el principio).
    func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage
    /// Página hacia atrás, estrictamente antes del cursor (historial antiguo).
    func page(in id: ConversationID, before: MessageCursor, limit: Int) async throws(MessagingError) -> MessagePage
    /// Mensajes confirmados posteriores al cursor, en vivo (sin límite de ventana; §6.3).
    func live(in id: ConversationID, after: MessageCursor?) -> AsyncThrowingStream<[ServerMessage], MessagingError>
}

public protocol OutboxStore: Sendable {          // persistente y con espacio de nombres por identidad (§6.5)
    func enqueue(_ message: OutgoingMessage) async throws
    func next() async throws -> OutgoingMessage?  // el más antiguo en estado pending, FIFO global
    func markSent(_ id: MessageID, receipt: StoreReceipt) async throws
    func markFailed(_ id: MessageID, _ error: MessagingError) async throws
    func retry(_ id: MessageID) async throws      // failed → pending (acción del usuario)
}

public protocol MessageCache: Sendable {         // historial confirmado y cursor de continuidad
    func timeline(_ id: ConversationID, limit: Int) async throws -> [ServerMessage]
    func merge(_ messages: [ServerMessage], in id: ConversationID) async throws   // idempotente por MessageID
    func syncedThrough(_ id: ConversationID) async throws -> MessageCursor?       // §6.3
    func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws
}

public actor MessageSyncEngine { /* §6.2 */ }
```

**Implementaciones en Infrastructure:**
- `FirestoreConversationRepository` y `FirestoreMessageRepository`;
- `FileOutboxStore` y `FileMessageCache`: archivos JSON, escritura atómica, protección `completeUntilFirstUserAuthentication` y ninguna dependencia nueva;
- dobles `InMemory…` y `Faulty…` para las pruebas, con retardos, tiempos agotados y confirmaciones tardías inyectables.

Los contratos provisionales actuales de `QSymMessaging` se sustituyen. Hoy solo los usan los dobles locales.

## 4. Conversaciones

### 4.1 Datos

```
conversations/{cid}            cid = dm1_<m0>_<m1>
  members:   [m0, m1]          m0 < m1 (bytes ASCII), QSym ID con perfil existente
  createdBy: m0 | m1           el QSym ID de quien la crea
  createdAt: timestamp         = request.time
```

### 4.2 Orden canónico obligatorio en el servidor (corrección 1)

La regla de creación exige **todas** estas condiciones. No hay ninguna alternativa más laxa:
- `members[0] < members[1]`, por comparación de cadenas;
- `cid == 'dm1_' + members[0] + '_' + members[1]`;
- `createdBy == myQsymId()`, y ese ID es uno de los miembros;
- los dos miembros son QSym ID válidos con perfil.

**Consecuencias:**
- Con las mismas dos identidades solo existe **un** `cid` posible.
- `dm1_B_A` se rechaza aunque `dm1_A_B` no exista.
- Una conversación A–A es imposible, porque `<` es estricto.

**Prueba de bloqueo antes de C1:** el ensayo en el emulador **debe** demostrar que funcionan la
comparación `<` entre cadenas y la concatenación en las reglas. Si no funcionaran, **C1 no
empieza** y se lleva a LF’AZ una alternativa igual de estricta. No se acepta ninguna regla que
permita A–B y B–A por separado.

### 4.3 Lectura, creación y concurrencia (corrección 2)

```
allow get: if hasIdentity() && (
      (resource == null && myQsymId() in cid.split('_'))   // inexistente: solo si me incluye → "no existe"
   || (resource != null && myQsymId() in resource.data.members));
allow list: if hasIdentity() && myQsymId() in resource.data.members;   // exige array-contains del propio ID
allow create: if <§4.2> && exists(profilePath(m0)) && exists(profilePath(m1))
              && request.resource.data.createdAt == request.time;
// sin update ni delete
```

| Caso | Resultado |
| --- | --- |
| Leer `dm1_` de una conversación **propia que aún no existe** | «no existe» (no es un error de permisos). El cliente sabe que debe crearla |
| Leer una conversación **ajena**, exista o no | 403 en los dos casos. No se filtra si existe |

**Apertura (`openDirectConversation`):** es una **transacción** de Firestore que lee la conversación
y solo la crea si no existe. Las transacciones requieren servidor y se reintentan solas ante
contención.

**Dos iPhone que la abren a la vez:**
1. Las dos transacciones leen «no existe».
2. La primera confirma.
3. La segunda falla por contención y la reintenta el SDK.
4. En el reintento lee «existe» y no escribe.

Resultado: **un solo documento** y los dos clientes reciben la misma conversación.

**Si aun así llegara un 403 al crear** (por ejemplo, otra creación entre medias fuera de una
transacción):
1. Se vuelve a leer desde el servidor.
2. Si existe y me incluye, éxito.
3. Si no, error definitivo `notAllowed`.

**Pruebas obligatorias (emulador):**
- lectura de una propia inexistente → «no existe»;
- lectura de una ajena, exista o no → 403;
- 10 aperturas concurrentes de la misma pareja desde 2 clientes → 1 documento, 10 éxitos y el mismo `cid`;
- intentos de crear con B–A, A–A, un `cid` falso, un tercero, un miembro sin perfil, `createdBy` de otro o campos extra → todos 403.

## 5. Mensajes

### 5.1 Datos

```
conversations/{cid}/messages/{mid}     mid = ULID (26, Crockford mayúsculas)
  senderId:        string              = myQsymId()
  body:            string              §5.3
  clientCreatedAt: timestamp           informativo
  createdAt:       timestamp           = request.time (orden)
```

### 5.2 Reglas

```
function isMember(cid) {
  return hasIdentity() && exists(convPath(cid)) && myQsymId() in get(convPath(cid)).data.members;
}
match /messages/{mid} {
  allow get, list: if isMember(cid);
  allow create: if isMember(cid)
    && mid.matches('^[0-7][0-9A-HJKMNP-TV-Z]{25}$')      // 128 bits exactos (§15 P1)
    && request.resource.data.keys().hasOnly(['senderId', 'body', 'clientCreatedAt', 'createdAt'])
    && request.resource.data.keys().hasAll(['senderId', 'body', 'clientCreatedAt', 'createdAt'])
    && request.resource.data.senderId == myQsymId()
    && request.resource.data.body is string
    && request.resource.data.body.toUtf8().size() >= 1
    && request.resource.data.body.toUtf8().size() <= 16384
    && !request.resource.data.body.matches('(?s).*\\x{0000}.*')
    && request.resource.data.clientCreatedAt is timestamp
    && request.resource.data.createdAt == request.time;
  // sin update ni delete
}
```

### 5.3 Límites de texto: una única unidad medible en el servidor

- **Servidor:** de 1 a **16 384 bytes UTF-8**, sin U+0000. Es la única medida que el servidor puede
  calcular sin ambigüedad; el mismo criterio que el nombre visible en la política Unicode.
- **Cliente:**
  - recorta los extremos;
  - exige al menos un carácter visible;
  - aplica **≤ 4 096 grafemas** (por comodidad) **y** ≤ 16 384 bytes UTF-8 (el límite del servidor).
- **Se elimina** el límite de «4 096» en las reglas: `size()` del servidor no cuenta grafemas y causaría discrepancias.
- **El texto se guarda tal cual, byte a byte:** sin normalizar NFC ni NFD. Las pruebas exigen igualdad exacta de bytes de extremo a extremo.

## 6. Sincronización

### 6.1 Outbox de QSym frente a escrituras pendientes de Firebase (corrección 3)

- **Regla:** la mensajería **nunca** usa escrituras de Firestore que el SDK pueda encolar.
  - `store` es **siempre una transacción**. Firestore no encola las transacciones sin conexión: fallan de inmediato con `unavailable`.
  - Por tanto, **el SDK nunca tiene mensajes pendientes**. El único registro de lo no enviado es el outbox de QSym.
  - La caché persistente de Firestore sigue activa: la identidad la necesita para restaurarse sin conexión. Pero en mensajería solo almacena **lecturas**.
- **Transacción `store(m)`:**
  1. Leer `messages/{m.id}`.
     - Si existe con el mismo `senderId` y `body` → recibo `.alreadyStored` con su `createdAt`.
     - Si existe con otro contenido → `MessagingError.idCollision` (definitivo).
  2. Si no existe, escribirlo con `createdAt = serverTimestamp()` y confirmar.
  3. Tras confirmar, leer `messages/{m.id}` **del servidor** (`source: .server`) para obtener `createdAt`. Devolver `.stored` con esa hora.
  4. Si esa lectura falla, el resultado es `outcomeUnknown`: el mensaje sigue `pending` y el siguiente intento lo resuelve por el paso 1.

### 6.2 Motor de sincronización: sin envíos concurrentes (corrección 3)

- **Un solo envío en curso, para toda la app.** `MessageSyncEngine` es un `actor` con un único bucle de vaciado. Llamar a `flush()` varias veces solo **despierta** ese bucle; nunca abre otro.
  - El orden FIFO global implica FIFO por conversación.
  - Con 2 dispositivos y uso interno, el rendimiento no es una limitación.
- **Cada intento lleva un número.** Por cada envío se guarda en el outbox un `attemptID` creciente.
  - Un resultado que llega tarde, de un intento al que ya se le agotó el tiempo:
    - si confirma (`StoreReceipt`), se **aplica**, porque `pending` → `sent` siempre es válido;
    - si es un error, se **descarta**: el mensaje solo pasa a `failed` por el intento vigente.
  - Ningún resultado puede sacar a un mensaje de `sent`.
- **Tiempo límite:** 20 s por intento. Al agotarse, el mensaje sigue `pending` con `outcomeUnknown` y se reintenta con `RetryPolicy`.
  - La reconciliación de §6.1 paso 1 garantiza que el reintento no duplica.
  - La tarea de Firestore que siguiera viva puede terminar después; solo se acepta si confirma.
- **Cuándo se envía:**
  - al llamar a `send` con red;
  - al recuperar la red (`ConnectivityChecking`);
  - al volver a primer plano;
  - cada `RetryPolicy.delay` mientras queden pendientes.

### 6.3 Recepción sin huecos: cursores y paginación (corrección 4)

- **Cursor** = `(serverCreatedAt, messageID)`, la misma clave del orden.
- **Invariante de la caché:** `syncedThrough(cid)` = el último cursor tras el cual la caché tiene **todos** los mensajes del servidor. Solo avanza cuando una página o un evento en vivo es contiguo.

**Al abrir una conversación:**
1. **Mostrar la caché** al instante, más los pendientes del outbox.
2. **Ponerse al día hacia delante:** páginas `after: syncedThrough, limit: 200` hasta que una vuelva incompleta. Cada página se fusiona por ID y avanza el cursor. Así, por muchos mensajes que se acumulen sin conexión, **no quedan huecos**.
3. **En vivo:** el listener `live(after: syncedThrough)` usa `orderBy(createdAt).orderBy(__name__).startAfter(cursor)`, **sin ventana de 100**. Cada evento confirmado avanza el cursor.
4. **Historial antiguo, bajo demanda** (al desplazarse hacia arriba): `page(before: oldestCached, limit: 50)`, en orden descendente.
5. **Al reconectar:** se repite el paso 2 desde `syncedThrough` antes de reanudar el paso 3. Si el listener cayó, ningún evento se pierde.

**Primera apertura (caché vacía):** `page(before: ∞, limit: 50)` da los 50 más recientes. Desde ahí, el
paso 3 y el historial antiguo por el paso 4. El cursor de continuidad empieza en el más reciente
recibido.

### 6.4 Clasificación única de errores (corrección 5)

`MessagingError` es el único tipo que sale de Infrastructure.

| Error del dominio | Origen (Firestore o cliente) | Efecto en el outbox |
| --- | --- | --- |
| `offline` | `unavailable` sin conexión; el motor no intenta sin red | sigue `pending`; se reintenta al reconectar |
| `transient` | `unavailable` con red, `deadline-exceeded`, `aborted`, `internal`, `resource-exhausted` (cuota de Spark; espera hasta 15 min) | sigue `pending`; se reintenta con `RetryPolicy` |
| `outcomeUnknown` | tiempo agotado tras enviar, o falla la lectura posterior a la confirmación | sigue `pending`; el siguiente intento reconcilia (§6.1 paso 1) |
| `notAllowed` | `permission-denied`: no soy miembro, la conversación no existe, sesión sin identidad o regla incumplida | **`failed`** definitivo; «Reintentar» solo tras volver a validar |
| `invalidMessage` | el cliente rechaza el texto (§5.3) antes de encolarlo | no se encola |
| `idCollision` | el ID existe con otro contenido | **`failed`** definitivo; «Reintentar» genera un **ID nuevo** |
| `unauthenticated` | sin sesión de Auth | sigue `pending`; se avisa en la interfaz |

**Contradicción eliminada:**
- Como `store` lee antes de escribir, un reenvío **nunca** produce 403 por «el documento ya existe».
- Por tanto, **un 403 siempre es `notAllowed`, definitivo**: no hay ningún caso de «403 sin documento → reintentar».

### 6.5 Estado `sent` y caché por identidad (correcciones 6 y 7)

- **Cuándo un mensaje está enviado:**
  - Solo `markSent(id, receipt)` lo pasa a `sent`, y el recibo **exige** `serverCreatedAt`.
  - El eco local de Firestore y el tiempo agotado nunca bastan.
  - En la interfaz, «Enviado» significa «confirmado por el servidor».
- **Datos locales separados por identidad:** el outbox y la caché viven en `Application Support/QSym/<QSymID>/…`.
  - Al cambiar o restaurar la identidad, solo se abre su propio espacio.
  - Un outbox de otra identidad **no se envía nunca**: el motor comprueba que el `senderId` coincide con la identidad activa.

## 7. Índices de Firestore (corrección 8)

| Consulta | Índice |
| --- | --- |
| `conversations` donde `members array-contains me`, `orderBy(createdAt desc)` | **Compuesto**: colección `conversations`, `members` ARRAY_CONTAINS + `createdAt` DESC |
| `messages`: `orderBy(createdAt).orderBy(__name__)`, `startAfter` (en los dos sentidos) | Índice simple automático de `createdAt`, ascendente y descendente |
| `messages.body` | **Exención** del índice simple: nunca se consulta, y así se ahorran almacenamiento y escrituras de índice |

Propuesta para `firebase/firestore.indexes.json`. Se ensaya en el emulador y **no se despliega**
sin autorización.

```json
{
  "indexes": [
    { "collectionGroup": "conversations", "queryScope": "COLLECTION",
      "fields": [ { "fieldPath": "members", "arrayConfig": "CONTAINS" },
                  { "fieldPath": "createdAt", "order": "DESCENDING" } ] }
  ],
  "fieldOverrides": [
    { "collectionGroup": "messages", "fieldPath": "body", "indexes": [] }
  ]
}
```

## 8. Cuotas de Spark (corrección 9)

**Cuotas diarias:**

| Recurso | Límite |
| --- | --- |
| Lecturas | 50 000 |
| Escrituras | 20 000 |
| Borrados | 20 000 |
| Almacenamiento total | 1 GiB |
| Salida de datos | 10 GiB al mes |

Si una cuota se agota, Spark **rechaza** las operaciones (`resource-exhausted` → `transient`) y no cobra nada.

**Cómo se cuenta:**
- Cada `get()` o `exists()` de las reglas cuenta como una lectura. Dentro de una misma petición, las repetidas sobre el mismo documento cuentan una vez.
- Para un `list` o un listener, las reglas se evalúan **una vez por consulta**, no por documento.
- Una consulta sin resultados cuenta 1 lectura.

| Operación | Lecturas | Escrituras |
| --- | --- | --- |
| **Enviar** (transacción: lectura del mensaje + `get` de las reglas: `accounts` y la conversación) | 1 + 2 | — |
| · confirmación (las reglas de `create`: `accounts` y la conversación) | 2 | 1 |
| · lectura posterior del servidor (`createdAt`) | 1 + 2 | — |
| · entrega a los listeners (emisor y receptor) | 2 | — |
| **Total por mensaje enviado** | **≈ 10** | **1** |
| Reconciliación (`outcomeUnknown`) | ≈ 3 por reintento | 0 |
| Ponerse al día (por página de hasta 200) | n + 2 (n = mensajes nuevos; mín. 1) | — |
| Página de historial (50) | 50 + 2 | — |
| Abrir el listener en vivo (sin novedades) | 1 + 2 | — |
| Lista de conversaciones (listener) | k + 2 (k conversaciones) + 1 por cambio | — |
| Apertura y creación de conversación (transacción) | 1 + 3 a 5 (reglas: `accounts` y 2 perfiles) | 1 solo la primera vez |
| Restaurar la identidad al arrancar (ya existe) | ≈ 3 | — |

Los listeners caídos más de 30 minutos no se vuelven a cobrar enteros: la reconexión empieza en el
cursor, así que solo cuesta lo nuevo más el mínimo.

**Escenarios diarios con 2 iPhone:**

| Escenario | Lecturas | Escrituras | % de lecturas | % de escrituras |
| --- | --- | --- | --- | --- |
| Validación de C5 (≈ 200 mensajes, 30 aperturas, 10 páginas de historial, 10 reconexiones y 20 arranques) | 2 000 + 30×(3+10) + 10×52 + 10×5 + 20×3 + lista ≈ **3 100** | ≈ 200 | ≈ 6 % | ≈ 1 % |
| Intensivo (1 000 mensajes, 100 aperturas, 50 páginas, 50 reconexiones, 50 arranques) | 10 000 + 1 300 + 2 600 + 250 + 150 + lista ≈ **14 500** | ≈ 1 000 | ≈ 29 % | ≈ 5 % |
| Fallos repetidos (100 reconciliaciones más) | + 300 | — | + 0,6 % | — |

**Almacenamiento:** ≈ 0,6 KB por mensaje con metadatos, gracias a la exención de `body`. 10 000
mensajes ocupan unos 6 MB, el 0,6 % del límite.

**Vigilancia:** en C5 se anota el uso de *Firebase → Uso* antes y después de las pruebas.

## 9. Seguridad y privacidad

- **Sin cifrado de extremo a extremo.** Los mensajes viajan con TLS y Google los guarda cifrados, pero quien administre `lfaz-qsym-dev` puede leerlos. **Solo textos ficticios.** El cifrado de extremo a extremo vendrá en un sprint propio, con bibliotecas auditadas.
- **Aislamiento:**
  - solo los miembros leen la conversación y sus mensajes;
  - nadie escribe como otro;
  - los mensajes y las conversaciones son inmutables;
  - nadie lista conversaciones ajenas;
  - leer una conversación inexistente no revela si existe una ajena (§4.3).
- **Sin UID de Firebase** en los datos de mensajería. Los registros y los informes **nunca** incluyen el texto de los mensajes.
- **Identidades de prueba:** las pruebas físicas usan solo `@lfaz_prueba_a` y `@lfaz_prueba_b`. Las identidades actuales no se tocan.

## 10. Etapas y criterios de aceptación

Común a todas las etapas: **CI en verde** (unitarias, emulador, reglas y guardrails), **un informe
por etapa** y **autorización** para pasar a la siguiente.

| Etapa | Entregables | Criterios de aceptación |
| --- | --- | --- |
| **C0 · Bloqueo previo** (desde `main`, tras integrar Identity Preview) | Ensayo en el emulador de las reglas de §4.2 y §5.2 y de los índices de §7 · **compilación temprana** de los contratos de §3 con errores tipados (§15 P7) | `<` y la concatenación funcionan; `dm1_B_A` → 403; la regla del ULID acepta `7ZZ…Z` y rechaza `8000…0` · los contratos compilan en la CI con Swift 6 estricto y un doble mínimo los implementa. Si algo falla, C1 no empieza |
| **C1 · Conversaciones** | `DirectConversationID`, `ConversationRepository`, reglas de `conversations`, «Enviar mensaje» desde la búsqueda o el perfil, y la lista | Simetría A/B → mismo `cid` · 10 aperturas concurrentes → 1 documento · creaciones prohibidas → 403 · lectura propia inexistente → «no existe» · lectura ajena → 403 · la lista solo muestra las propias |
| **C2 · Tiempo real** | `store` transaccional, `live` con cursor y vista de conversación | p95 ≤ 2 s en el emulador y ≤ 3 s en los iPhone · orden idéntico en los dos lados con envíos alternos y simultáneos · `sent` solo con `serverCreatedAt` |
| **C3 · Persistencia y recuperación** | Outbox, caché, cursores, paginación, motor de envío único y clasificación de errores | 50 mensajes sin red → entregados en orden y una sola vez · cierre con pendientes → reenvío exacto · confirmación perdida → `alreadyStored` sin duplicado · resultado tardío tras tiempo agotado → no altera `sent` ni produce `failed` · 300 mensajes acumulados sin conexión → la puesta al día no deja huecos (comparación con el servidor) · historial sin red desde la caché |
| **C4 · Reglas y pruebas negativas** | Reglas finales y su huella, índices, batería negativa, `smoke-test.sh` ampliado y plan de despliegue y reversión | Todos los casos de §4.3 y §5.2 denegados (ajeno, suplantación, update/delete, ID no válido, campos de más o de menos, `createdAt` del cliente, cuerpo vacío o > 16 384 bytes, U+0000) · **regresión de identidad: P2 12/12** · reversión a la identidad sola y a la denegación total ensayadas |
| **C5 · Distribución y validación física** | Con autorización: reglas e índices en la consola, pruebas de humo de mensajería, build 0.2.0 por el procedimiento de referencia, protocolo físico | Índices compuestos en estado «Habilitado» en el proyecto remoto y consultas de §7 ejercidas por las pruebas de humo sin `FAILED_PRECONDITION` (§15 P6) · cero duplicados y cero pérdidas (comprobación de solo lectura en la consola) · mismo orden en los dos iPhone · recuperación tras modo avión, cierre y reinicio · 4G y Wi-Fi · uso de cuota anotado |

**Pruebas añadidas (corrección 7):**

| Grupo | Casos mínimos |
| --- | --- |
| Límites Unicode | 1 byte; exactamente 16 384 bytes; 16 385 → rechazo; 4 096 grafemas con emoji ZWJ y banderas; marcas combinantes; NFC y NFD **se conservan byte a byte**; RTL con controles bidireccionales; solo espacios → rechazo en el cliente; U+0000 → rechazo en el cliente y el servidor |
| ULID | Alfabeto y longitud; mayúsculas; monotonía dentro del mismo milisegundo (10 000 generados en 1 ms → ordenados y únicos); 10⁶ sin colisiones; la regla rechaza minúsculas, I, L, O, U, longitudes de 25 o 27 y un primer carácter mayor que 7 (§15 P1) |
| Orden determinista | El mismo conjunto en 100 órdenes de llegada distintos → la misma línea de tiempo; empates de `createdAt` resueltos por ID; los pendientes al final; cliente y servidor (`orderBy(createdAt, __name__)`) coinciden |
| Caché por identidad | Dos identidades → espacios separados; cambio de identidad → no se ve ni se envía nada de la otra; un outbox con otro `senderId` → se ignora |
| Concurrencia del motor | 100 `send` y 50 `flush` concurrentes → un solo envío en curso en todo momento, FIFO y cero duplicados; resultados tardíos, tiempos agotados y errores inyectados → transiciones válidas según §6.2 |

## 11. Sustitución futura por infraestructura de LF’AZ

- **Identificadores:** `cid` y ULID son de QSym, así que un backend propio puede usar las mismas claves y cursores.
- **Contratos:** los de §3 no tienen tipos de Firebase. Basta con otra implementación de `ConversationRepository` y `MessageRepository` (WebSocket, HTTP o una cola propia).
- **Reglas:** son una especificación de autorización verificable. Se trasladan como comprobaciones del servidor, con la misma batería negativa.
- **Requisitos portables al contrato del servidor:** escritura confirmada con hora del servidor, orden `(hora, ID)` y paginación por cursor.

## 12. Propuesta futura de etiquetas protegidas (sin cambios en GitHub)

**Etiqueta para las builds de First Connection:** `first-connection/vN`.

**Cambios en GitHub y en el repositorio** (todos con autorización y aplicados con el mismo
mecanismo que hoy):
1. **Conjuntos de reglas:** añadir `refs/tags/first-connection/v*` a los dos existentes:
   - inmutables: sin borrado, actualización ni *force push*;
   - creación restringida, con bypass solo para Admin.
2. **Entorno `testflight`:** añadir `first-connection/v*` a su política de etiquetas. Revisor obligatorio y sin bypass, como ahora.
3. **Workflow:** en `distribute.yml` y `verify-ref.sh`, aceptar `identity-preview/v*` **o** `first-connection/v*`, siempre con CI en verde para el commit de la etiqueta.
4. **Verificación:** ampliar `verify-protections.sh` y las comprobaciones de la CI (`check-distribution.sh`) con el patrón nuevo.
5. **Procedimiento de firma:** sin cambios (INTERNAL-DISTRIBUTION-PLAN §0).

## 13. Correcciones de LF’AZ incorporadas (revisión 2)

| # | Corrección | Dónde |
| --- | --- | --- |
| 1 | Orden canónico obligatorio en el servidor, sin alternativa laxa | §4.2 y C0 |
| 2 | Lectura y creación de conversaciones inexistentes y concurrencia | §4.3 |
| 3 | Outbox como único dueño de lo no enviado (transacciones) y motor con un solo envío en curso, que gestiona confirmaciones tardías | §6.1 y §6.2 |
| 4 | Cursores y paginación sin huecos | §6.3 |
| 5 | Clasificación única de errores; 403 siempre definitivo | §6.4 |
| 6 | `sent` solo con confirmación y hora del servidor | §3 (`StoreReceipt`) y §6.5 |
| 7 | Pruebas de Unicode, ULID, orden, caché por identidad y concurrencia | §10 |
| 8 | Índices | §7 |
| 9 | Cuotas revisadas, con reconciliación, listeners, paginación y reglas | §8 |
| 10 | Etiquetas protegidas (propuesta) | §12 |

## 14. Matriz de riesgos

| Riesgo | Prob. | Impacto | Mitigación | Verificación |
| --- | --- | --- | --- | --- |
| Conversaciones duplicadas A–B y B–A | Baja | Alto | `cid` canónico + `<` estricto en las reglas, sin alternativa | C0 y C1: `dm1_B_A` → 403; 10 aperturas concurrentes → 1 documento |
| Mensajes duplicados por reintento | Media | Alto | ULID como clave, transacción que reconcilia, sin update | C3: confirmación perdida y reinicio con pendientes |
| Mensajes perdidos sin conexión o al cerrar la app | Media | Alto | Outbox persistente en disco antes de mostrar; el SDK nunca guarda pendientes | C3 y C5: modo avión, cierre y reinicio |
| Huecos en el historial | Media | Medio | Cursor `syncedThrough`, puesta al día paginada, listener sin ventana | C3: 300 mensajes sin conexión comparados con el servidor |
| Orden distinto en cada iPhone | Baja | Medio | Orden `(createdAt, ID)` del servidor; FIFO de envío | C2 y C5 |
| Estado «Enviado» falso | Baja | Alto | `sent` solo con `StoreReceipt` y hora del servidor | Prueba unitaria del motor y C2 |
| Envíos concurrentes y carreras | Media | Medio | Actor con un solo envío en curso y `attemptID` | C3: prueba de concurrencia |
| Fuga de metadatos (existencia de conversaciones ajenas) | Baja | Medio | Lectura de inexistentes solo si el `cid` incluye mi ID; el resto → 403 | C1 y C4 |
| Mezcla de datos entre identidades en el dispositivo | Baja | Alto | Espacio de nombres por QSym ID y comprobación del `senderId` | C3: prueba de aislamiento |
| Discrepancia de límites de texto cliente/servidor | Media | Bajo | Un único límite medible (bytes UTF-8) | C4: límites exactos |
| Agotamiento de la cuota de Spark | Baja | Medio | Estimación ≤ 30 % en el escenario intensivo; `resource-exhausted` → pendiente; sin facturación | C5: uso anotado |
| Mensajes legibles por la administración del proyecto (sin cifrado de extremo a extremo) | Cierta | Medio | Solo textos ficticios; cifrado auditado en un sprint posterior | Revisión de datos en C5 |
| Spam (cualquiera con un QSym ID abre conversación) | Media | Bajo (interno) | Fase interna; solicitudes de contacto y bloqueo en el futuro | — |
| Regresión de la identidad al cambiar reglas | Baja | Alto | Las reglas de identidad no cambian; P2 12/12 obligatorio en C4 y C5 | C4 y C5 |
| Falta de runners macOS en GitHub | Media | Bajo | Relanzar; la cancelación no tiene efectos | Observado en F0 |
| SDK de iOS 27 obligatorio desde abril de 2027 | Cierta (fecha) | Medio | Planificar Xcode 27 antes de abril de 2027 | Aviso 90725 |
| Contratos con errores tipados que Swift 6 no compila como se diseñaron | Media | Medio | Compilación temprana en C0 con alternativa definida | C0 (§15 P7) |
| La caché del SDK de Firebase retiene mensajes fuera del control de QSym | Baja | Medio | La interfaz solo lee de la caché propia; cursores solo con datos del servidor | C3 (§15 P5) |
| Índice compuesto ausente o en construcción en el proyecto remoto | Media | Medio | Comprobación de su estado y pruebas de humo de las consultas | C5 (§15 P6) |

## 15. Precisiones del dictamen técnico de LF’AZ (revisión 3)

La revisión 2 recibió dictamen técnico favorable el 2026-12-07 con estas 7 precisiones, que pasan a
ser requisitos.

### P1 · Validación completa de ULID de 128 bits

- 26 caracteres Crockford codifican 130 bits; un ULID tiene **128**. Por tanto, el **primer carácter va de `0` a `7`**: cualquier otro desbordaría los 128 bits.
- **Regla del servidor:** `^[0-7][0-9A-HJKMNP-TV-Z]{25}$` (§5.2).
- **Cliente** (`MessageID.init?(_:)`): decodifica a 128 bits y rechaza:
  - longitud distinta de 26, minúsculas, `I`, `L`, `O`, `U` o cualquier carácter fuera del alfabeto;
  - el primer carácter mayor que `7`.
- **Generación monótona:** si la parte aleatoria de 80 bits se desborda dentro del mismo milisegundo, el generador **espera al milisegundo siguiente**; nunca vuelve a empezar desde cero ni repite un ID.
- **Pruebas:** `00000000000000000000000000` y `7ZZZZZZZZZZZZZZZZZZZZZZZZZ` válidos; `80000000000000000000000000` rechazado por el cliente y por la regla; codificar y decodificar es la identidad en 10⁶ valores aleatorios; el desbordamiento de la parte aleatoria se prueba con un reloj y un generador inyectados.

### P2 · Control de transacciones y confirmaciones tardías

- **Transacción `store`:**
  - `maxAttempts` explícito (5) en `TransactionOptions`. Agotados, el resultado es `transient`.
  - El cuerpo de la transacción solo lee y crea; ejecutarlo varias veces no tiene efectos distintos.
- **Un mensaje, una transacción viva a la vez.** Cancelar la `Task` de Swift no cancela la transacción de Firestore. Por eso, al agotarse los 20 s:
  - el mensaje queda `pending` con `outcomeUnknown`;
  - el motor **no** lanza otro intento de ese mensaje hasta que la transacción anterior termine o pasen 60 s más;
  - mientras tanto el mensaje sigue al frente de la cola: **ningún mensaje posterior se envía antes** (orden causal).
- **Resultados tardíos:**
  - un recibo de cualquier intento se aplica si el mensaje sigue `pending` o `failed`;
  - un error solo cuenta si viene del intento vigente (`attemptID`);
  - nada saca a un mensaje de `sent`.
- **Pruebas:** con dobles `Faulty…` que retrasan, duplican y reordenan respuestas: transacción que confirma después del tiempo límite, dos intentos solapados del mismo mensaje y recibo tardío tras un `failed`.

### P3 · Persistencia del cursor solo con datos confirmados

- `syncedThrough` solo avanza con mensajes que traen `createdAt` del servidor y que no vienen de la caché del SDK:
  - en las páginas, lecturas con `source: .server`;
  - en el listener, instantáneas con `metadata.isFromCache == false` y sin `hasPendingWrites`.
- Una instantánea servida desde la caché del SDK puede mostrarse, pero **no mueve el cursor**.
- **Orden de escritura:** primero se guardan los mensajes en la caché propia; después, el cursor. Si la app se cierra entre los dos pasos, la puesta al día los vuelve a pedir y la fusión por ID los ignora.
- **Nunca** se escribe un cursor a partir de un mensaje pendiente del outbox.

### P4 · Comparación exacta de bytes UTF-8

- En Swift, `==` entre `String` usa **equivalencia canónica**: `"é"` en NFC y en NFD son iguales. Esa comparación **no sirve** para reconciliar.
- La reconciliación de §6.1 paso 1 compara `Array(body.utf8)` del documento con el del outbox. Si difieren en un solo byte, es `idCollision`.
- **Pruebas:** el mismo texto en NFC y en NFD con el mismo ID → `idCollision`; el texto recibido es igual, byte a byte, al enviado en el emulador y en los iPhone.

### P5 · Aislamiento de la caché propia y la del SDK de Firebase

- **Caché propia** (outbox, historial y cursores):
  - en `Application Support/QSym/<QSymID>/`;
  - protección `completeUntilFirstUserAuthentication`;
  - excluida de la copia de seguridad.
- **Caché del SDK:** es una por proyecto y no distingue identidades; la identidad la necesita para restaurarse sin conexión, así que se mantiene activa.
  - La interfaz **nunca** lee mensajes de la caché del SDK; solo de la caché propia.
  - Las lecturas que alimentan la caché propia siguen P3.
  - En 0.2.0 no se puede cambiar de identidad sin perder la sesión. Si una versión futura añade cerrar sesión, deberá llamar a `terminate()` y `clearPersistence()` antes de abrir otra identidad.
- **Pruebas:** con dos identidades, cada una solo ve sus propios archivos; un outbox con otro `senderId` se ignora; la interfaz sin red muestra la caché propia aunque la del SDK esté vacía.

### P6 · Validación de los índices compuestos en el entorno remoto (C5)

- Antes de las pruebas de humo de mensajería, LF’AZ comprueba en la consola que los índices de §7 están en estado **«Habilitado»**. El despliegue de índices requiere autorización.
- Las pruebas de humo ejecutan **cada consulta** de §7 contra el proyecto remoto: la lista de conversaciones y las páginas hacia delante y hacia atrás.
- Si alguna devuelve `FAILED_PRECONDITION` (falta un índice), C5 se detiene. El resultado se anota con el estado de cada índice.

### P7 · Compilación temprana de los contratos asíncronos con errores tipados

- En C0, antes de escribir lógica, se compilan en la CI (Swift 6, concurrencia estricta) los protocolos de §3 con `throws(MessagingError)` y un doble mínimo que los implementa.
- **Punto que C0 debe confirmar:** los inicializadores de `AsyncThrowingStream` solo admiten `Failure == any Error`. Si se confirma:
  - `live` y `conversations` devuelven un tipo propio `MessagingStream<Element>`: un `AsyncSequence` cuyo `Failure` es `MessagingError` (iOS 18 o posterior; QSym exige iOS 26);
  - ninguna firma pública pierde el error tipado.
- **Criterio:** los contratos compilan sin avisos, y una prueba consume cada flujo con `do throws(MessagingError)`.

## 16. Observaciones de LF’AZ para C3 (2026-12-08)

Se incorporan como requisitos de C3, además de §15 P2 y P3:

1. **Transacciones solapadas tras un tiempo agotado.** Si un intento supera los 20 s, su transacción de Firestore puede seguir viva y confirmar más tarde. C3 debe garantizar que esto nunca produce un duplicado ni un estado incoherente:
   - un mensaje nunca tiene dos transacciones vivas a la vez; el siguiente intento espera a que la anterior termine o a que pasen 60 s más (§15 P2);
   - aun si se solaparan, las dos son idempotentes: leen antes de crear, el ID es la clave y las reglas prohíben `update`. La segunda acaba en `alreadyStored` con la hora de la primera;
   - **prueba obligatoria:** dos transacciones del mismo mensaje lanzadas a propósito en paralelo en el emulador → un solo documento y los dos resultados son recibos con la misma `serverCreatedAt`.
2. **Un único tratamiento de las instantáneas de la caché del SDK.** Una sola función decide qué hacer con cada instantánea y su relación con la caché propia:

   | Instantánea | Se muestra | Entra en la caché propia | Mueve el cursor |
   | --- | --- | --- | --- |
   | Del servidor (`isFromCache == false`), sin escrituras pendientes | Sí | Sí, fusionada por ID | Sí, si es contigua (§6.3) |
   | De la caché del SDK (`isFromCache == true`) | No: la interfaz usa la caché propia | No | No |
   | Con `hasPendingWrites` | No aplica: la mensajería no usa escrituras encolables (§6.1); si aparece, es un error de programación y se registra | No | No |

   - **Prueba obligatoria:** la misma secuencia de instantáneas (servidor, caché y servidor otra vez) produce la misma caché propia y el mismo cursor, sea cual sea el orden en que lleguen las de caché.
