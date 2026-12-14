import Foundation
import QSymCore
import QSymIdentity
import Synchronization

// Almacenamiento local de la mensajería (SPEC-001-C §3, §6.2, §6.3, §6.5 y §15 P2, P3 y P5).
// Las implementaciones en archivos viven en QSymInfrastructure; aquí están los contratos y los
// dobles en memoria (entorno local y pruebas).

/// Fallo del almacenamiento local. Nunca se oculta: quien llama decide qué mostrar.
public enum LocalStoreError: String, Error, Equatable, Sendable, LocalizedError {
    /// Sin espacio en el dispositivo.
    case insufficientStorage
    /// La escritura no se completó (interrumpida o rechazada por el sistema). El estado anterior se conserva.
    case writeFailed
    /// La carpeta de mensajes de la identidad no se pudo crear: no se puede guardar nada.
    case storageUnavailable

    public var errorDescription: String? {
        switch self {
        case .insufficientStorage: "No hay espacio suficiente en el dispositivo para guardar el mensaje."
        case .writeFailed: "No se pudo guardar el mensaje en el dispositivo."
        case .storageUnavailable: "QSym no puede guardar mensajes en este dispositivo ahora mismo, así que no se pueden enviar. Tu texto se conserva. Libera espacio o vuelve a abrir QSym."
        }
    }
}

/// Algo que el almacenamiento encontró al cargar y que la interfaz debe poder contar.
public struct LocalStoreIssue: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        /// Un archivo no se pudo leer; se apartó (cuarentena), no se borró.
        case quarantined
        /// Un mensaje de otra identidad en este espacio: se ignora y nunca se envía.
        case foreignSender
    }

    public let kind: Kind
    public let file: String

    public init(kind: Kind, file: String) {
        self.kind = kind
        self.file = file
    }
}

/// Mensaje propio en el outbox, con su estado y su contador de intentos (§6.2).
public struct OutboxEntry: Identifiable, Equatable, Sendable, Codable {
    public var message: OutgoingMessage
    public var state: OutgoingState
    /// Orden de llegada al outbox: FIFO global.
    public let sequence: UInt64
    /// Último intento iniciado. Un error solo cuenta si viene de este intento (§15 P2).
    public var attemptID: UInt64
    /// Intentos fallidos reintentables consecutivos (para la espera de `RetryPolicy`).
    public var retryableFailures: Int
    /// Último error, también mientras sigue pendiente (por ejemplo, `outcomeUnknown`).
    public var lastError: MessagingError?

    public init(message: OutgoingMessage, state: OutgoingState = .pending, sequence: UInt64, attemptID: UInt64 = 0, retryableFailures: Int = 0, lastError: MessagingError? = nil) {
        self.message = message
        self.state = state
        self.sequence = sequence
        self.attemptID = attemptID
        self.retryableFailures = retryableFailures
        self.lastError = lastError
    }

    public var id: MessageID { message.id }
    public var isPending: Bool { state == .pending }
}

/// Outbox persistente por identidad (§6.1 y §6.2).
///
/// - `enqueue` **persiste antes de devolver**: si falla, el mensaje no existe y no se muestra.
/// - Ningún método saca a un mensaje de `sent`.
public protocol OutboxStore: Sendable {
    func enqueue(_ message: OutgoingMessage) async throws(LocalStoreError) -> OutboxEntry
    /// Todas las entradas, en orden FIFO.
    func entries() async -> [OutboxEntry]
    /// Inicia un intento: incrementa y guarda `attemptID`.
    func beginAttempt(_ id: MessageID) async throws(LocalStoreError) -> UInt64
    /// Aplica un recibo de cualquier intento si el mensaje sigue `pending` o `failed`.
    func markSent(_ id: MessageID, receipt: StoreReceipt) async throws(LocalStoreError)
    /// Fallo reintentable del intento `attempt`: sigue `pending`. Ignorado si no es el intento vigente.
    func recordRetryable(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError)
    /// Fallo definitivo del intento `attempt`: pasa a `failed`. Ignorado si no es el vigente o ya está `sent`.
    func markFailed(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError)
    /// `failed` → `pending` (acción del usuario). Con `newID`, sustituye el ID (tras `idCollision`).
    func retry(_ id: MessageID, newID: MessageID?) async throws(LocalStoreError)
    /// Retira mensajes `sent` que ya están en la caché confirmada.
    func removeConfirmed(_ ids: Set<MessageID>) async throws(LocalStoreError)
    /// Incidencias encontradas al cargar (cuarentena, remitentes ajenos).
    func issues() async -> [LocalStoreIssue]
}

/// Historial confirmado y cursor de continuidad, por conversación (§6.3 y §15 P3).
///
/// Orden de escritura: primero los mensajes, después el cursor. El cursor solo avanza con datos
/// del servidor ya guardados.
public protocol MessageCache: Sendable {
    /// Los `limit` más recientes, en orden ascendente.
    func timeline(_ id: ConversationID, limit: Int) async -> [ServerMessage]
    /// Hasta `limit` mensajes estrictamente anteriores al cursor, en orden ascendente.
    func messages(_ id: ConversationID, before: MessageCursor, limit: Int) async -> [ServerMessage]
    /// Todos los mensajes guardados de la conversación, en orden.
    func all(_ id: ConversationID) async -> [ServerMessage]
    /// Fusión idempotente por ID.
    func merge(_ messages: [ServerMessage], in id: ConversationID) async throws(LocalStoreError)
    func syncedThrough(_ id: ConversationID) async -> MessageCursor?
    func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws(LocalStoreError)
    /// Si hay historial más antiguo en el servidor que no está guardado.
    func hasOlderOnServer(_ id: ConversationID) async -> Bool
    func setHasOlderOnServer(_ value: Bool, in id: ConversationID) async throws(LocalStoreError)
    /// Si la conversación se abrió alguna vez con esta identidad (permite mostrarla sin red).
    func knows(_ id: ConversationID) async -> Bool
    func issues() async -> [LocalStoreIssue]
}

// MARK: - Lógica común (pura), compartida por las implementaciones en memoria y en archivos

/// Transiciones del outbox. Funciones puras: las implementaciones solo las aplican y guardan.
public enum OutboxRules {
    public static func ordered(_ entries: some Collection<OutboxEntry>) -> [OutboxEntry] {
        entries.sorted { $0.sequence < $1.sequence }
    }

    public static func beginAttempt(_ entry: inout OutboxEntry) -> UInt64 {
        entry.attemptID += 1
        return entry.attemptID
    }

    public static func markSent(_ entry: inout OutboxEntry, receipt: StoreReceipt) {
        entry.state = entry.state.applying(receipt)
        if entry.state.isSent { entry.lastError = nil }
    }

    /// `true` si se aplicó.
    @discardableResult
    public static func recordRetryable(_ entry: inout OutboxEntry, _ error: MessagingError, attempt: UInt64) -> Bool {
        guard entry.attemptID == attempt, entry.isPending else { return false }
        entry.retryableFailures += 1
        entry.lastError = error
        return true
    }

    @discardableResult
    public static func markFailed(_ entry: inout OutboxEntry, _ error: MessagingError, attempt: UInt64) -> Bool {
        guard entry.attemptID == attempt, !entry.state.isSent else { return false }
        entry.state = entry.state.applying(error)
        entry.lastError = error
        return true
    }

    public static func retry(_ entry: OutboxEntry, newID: MessageID?) -> OutboxEntry? {
        guard case .failed = entry.state else { return nil }
        var message = entry.message
        if let newID {
            message = OutgoingMessage(id: newID, conversationID: message.conversationID, senderID: message.senderID, body: message.body, clientCreatedAt: message.clientCreatedAt)
        }
        return OutboxEntry(message: message, state: .pending, sequence: entry.sequence, attemptID: newID == nil ? entry.attemptID : 0)
    }
}

/// Fusión de la caché: por ID, en orden `(createdAt, ID)`.
public enum CacheRules {
    public static func merged(_ existing: [ServerMessage], with incoming: [ServerMessage]) -> [ServerMessage] {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for message in incoming where byID[message.id] == nil { byID[message.id] = message }
        return byID.values.sorted { $0.cursor < $1.cursor }
    }
}

// MARK: - Dobles en memoria

/// Outbox en memoria (entorno local y pruebas). Con `failWrites`, simula un disco que rechaza escrituras.
public final class InMemoryOutboxStore: OutboxStore {
    private struct State {
        var entries: [MessageID: OutboxEntry] = [:]
        var nextSequence: UInt64 = 1
        var failure: LocalStoreError?
    }

    private let state = Mutex(State())

    public init() {}

    /// Hace fallar las siguientes escrituras (o las restablece con `nil`).
    public func setWriteFailure(_ error: LocalStoreError?) { state.withLock { $0.failure = error } }

    private func mutate<T: Sendable>(_ body: (inout State) throws(LocalStoreError) -> T) throws(LocalStoreError) -> T {
        try state.withLock { (s) throws(LocalStoreError) -> T in
            if let failure = s.failure { throw failure }
            return try body(&s)
        }
    }

    public func enqueue(_ message: OutgoingMessage) async throws(LocalStoreError) -> OutboxEntry {
        try mutate { s in
            let entry = OutboxEntry(message: message, sequence: s.nextSequence)
            s.nextSequence += 1
            s.entries[message.id] = entry
            return entry
        }
    }

    public func entries() async -> [OutboxEntry] { state.withLock { OutboxRules.ordered($0.entries.values) } }

    public func beginAttempt(_ id: MessageID) async throws(LocalStoreError) -> UInt64 {
        try mutate { s in
            guard var entry = s.entries[id] else { return 0 }
            let attempt = OutboxRules.beginAttempt(&entry)
            s.entries[id] = entry
            return attempt
        }
    }

    public func markSent(_ id: MessageID, receipt: StoreReceipt) async throws(LocalStoreError) {
        try mutate { s in
            guard var entry = s.entries[id] else { return }
            OutboxRules.markSent(&entry, receipt: receipt)
            s.entries[id] = entry
        }
    }

    public func recordRetryable(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) {
        try mutate { s in
            guard var entry = s.entries[id] else { return }
            OutboxRules.recordRetryable(&entry, error, attempt: attempt)
            s.entries[id] = entry
        }
    }

    public func markFailed(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) {
        try mutate { s in
            guard var entry = s.entries[id] else { return }
            OutboxRules.markFailed(&entry, error, attempt: attempt)
            s.entries[id] = entry
        }
    }

    public func retry(_ id: MessageID, newID: MessageID?) async throws(LocalStoreError) {
        try mutate { s in
            guard let entry = s.entries[id], let replacement = OutboxRules.retry(entry, newID: newID) else { return }
            s.entries[id] = nil
            s.entries[replacement.id] = replacement
        }
    }

    public func removeConfirmed(_ ids: Set<MessageID>) async throws(LocalStoreError) {
        try mutate { s in
            for id in ids where s.entries[id]?.state.isSent == true { s.entries[id] = nil }
        }
    }

    public func issues() async -> [LocalStoreIssue] { [] }
}

/// Caché en memoria (entorno local y pruebas).
public final class InMemoryMessageCache: MessageCache {
    private struct Conversation {
        var messages: [ServerMessage] = []
        var cursor: MessageCursor?
        var hasOlder = false
    }

    private struct State {
        var conversations: [ConversationID: Conversation] = [:]
        var failure: LocalStoreError?
    }

    private let state = Mutex(State())

    public init() {}

    public func setWriteFailure(_ error: LocalStoreError?) { state.withLock { $0.failure = error } }

    private func mutate(_ id: ConversationID, _ body: (inout Conversation) -> Void) throws(LocalStoreError) {
        try state.withLock { (s) throws(LocalStoreError) in
            if let failure = s.failure { throw failure }
            body(&s.conversations[id, default: Conversation()])
        }
    }

    public func timeline(_ id: ConversationID, limit: Int) async -> [ServerMessage] {
        state.withLock { Array(($0.conversations[id]?.messages ?? []).suffix(limit)) }
    }

    public func messages(_ id: ConversationID, before: MessageCursor, limit: Int) async -> [ServerMessage] {
        state.withLock { Array(($0.conversations[id]?.messages ?? []).filter { $0.cursor < before }.suffix(limit)) }
    }

    public func all(_ id: ConversationID) async -> [ServerMessage] { state.withLock { $0.conversations[id]?.messages ?? [] } }

    public func merge(_ messages: [ServerMessage], in id: ConversationID) async throws(LocalStoreError) {
        try mutate(id) { $0.messages = CacheRules.merged($0.messages, with: messages) }
    }

    public func syncedThrough(_ id: ConversationID) async -> MessageCursor? { state.withLock { $0.conversations[id]?.cursor } }

    public func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws(LocalStoreError) {
        try mutate(id) { $0.cursor = cursor }
    }

    public func hasOlderOnServer(_ id: ConversationID) async -> Bool { state.withLock { $0.conversations[id]?.hasOlder ?? false } }

    public func setHasOlderOnServer(_ value: Bool, in id: ConversationID) async throws(LocalStoreError) {
        try mutate(id) { $0.hasOlder = value }
    }

    public func knows(_ id: ConversationID) async -> Bool { state.withLock { $0.conversations[id] != nil } }

    public func issues() async -> [LocalStoreIssue] { [] }
}

// MARK: - Almacenamiento no disponible (observación 1 de LF’AZ sobre C3)

/// Outbox cuando la carpeta de la identidad no se pudo crear. **No degrada a memoria:** toda
/// escritura falla con el motivo, así que ningún mensaje aparece como pendiente sin estar en disco
/// y el texto se queda en el campo. No hay nada que enviar.
public struct UnavailableOutboxStore: OutboxStore {
    public let reason: LocalStoreError

    public init(reason: LocalStoreError) { self.reason = reason }

    public func enqueue(_ message: OutgoingMessage) async throws(LocalStoreError) -> OutboxEntry { throw reason }
    public func entries() async -> [OutboxEntry] { [] }
    public func beginAttempt(_ id: MessageID) async throws(LocalStoreError) -> UInt64 { throw reason }
    public func markSent(_ id: MessageID, receipt: StoreReceipt) async throws(LocalStoreError) { throw reason }
    public func recordRetryable(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) { throw reason }
    public func markFailed(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) { throw reason }
    public func retry(_ id: MessageID, newID: MessageID?) async throws(LocalStoreError) { throw reason }
    public func removeConfirmed(_ ids: Set<MessageID>) async throws(LocalStoreError) { throw reason }
    public func issues() async -> [LocalStoreIssue] { [] }
}

/// Caché cuando la carpeta de la identidad no se pudo crear: vacía y sin escrituras. El
/// sincronizador informa `storageProblem` y el cursor nunca avanza.
public struct UnavailableMessageCache: MessageCache {
    public let reason: LocalStoreError

    public init(reason: LocalStoreError) { self.reason = reason }

    public func timeline(_ id: ConversationID, limit: Int) async -> [ServerMessage] { [] }
    public func messages(_ id: ConversationID, before: MessageCursor, limit: Int) async -> [ServerMessage] { [] }
    public func all(_ id: ConversationID) async -> [ServerMessage] { [] }
    public func merge(_ messages: [ServerMessage], in id: ConversationID) async throws(LocalStoreError) { throw reason }
    public func syncedThrough(_ id: ConversationID) async -> MessageCursor? { nil }
    public func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws(LocalStoreError) { throw reason }
    public func hasOlderOnServer(_ id: ConversationID) async -> Bool { false }
    public func setHasOlderOnServer(_ value: Bool, in id: ConversationID) async throws(LocalStoreError) { throw reason }
    public func knows(_ id: ConversationID) async -> Bool { false }
    public func issues() async -> [LocalStoreIssue] { [] }
}
