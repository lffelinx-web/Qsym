@preconcurrency import FirebaseFirestore
import Foundation
import os
import Synchronization
import QSymCore
import QSymIdentity
import QSymMessaging

/// Esquema de `conversations/{cid}/messages/{mid}` (SPEC-001-C §5.1). Debe coincidir con el
/// borrador de reglas `firebase/drafts/001-c/firestore.rules`.
///
/// | Campo | Tipo | Regla |
/// | --- | --- | --- |
/// | ID del documento | ULID | `^[0-7][0-9A-HJKMNP-TV-Z]{25}$` |
/// | `senderId` | string | QSym ID del remitente (= el de la sesión) |
/// | `body` | string | 1…16 384 bytes UTF-8, sin U+0000, guardado byte a byte |
/// | `clientCreatedAt` | timestamp | Informativo |
/// | `createdAt` | timestamp | `request.time`: la hora que ordena |
public enum FirestoreMessageSchema {
    public static let messages = "messages"
    static let fields: Set<String> = ["senderId", "body", "clientCreatedAt", "createdAt"]

    /// Mensaje confirmado, o `nil` si el documento no cumple el esquema o aún no tiene hora del servidor.
    static func message(id: String, conversationID: ConversationID, data: [String: Any]?) -> ServerMessage? {
        guard let data, Set(data.keys) == fields,
              let messageID = MessageID(id),
              let members = DirectConversationID.members(of: conversationID),
              let rawSender = data["senderId"] as? String, let sender = QSymID(rawSender), sender.rawValue == rawSender,
              sender == members.0 || sender == members.1,
              let body = data["body"] as? String, MessageBody.isStorable(body),
              data["clientCreatedAt"] is Timestamp,
              let createdAt = data["createdAt"] as? Timestamp
        else { return nil }
        return ServerMessage(id: messageID, conversationID: conversationID, senderID: sender, body: body, serverCreatedAt: QSymMessaging.ServerTimestamp(createdAt))
    }

    /// Qué hacer con cada instantánea del listener. **Una única función** decide (§15 P3 y §16.2).
    enum SnapshotDisposition: Equatable {
        /// Del servidor y sin escrituras pendientes: se emite.
        case accept
        /// Servida desde la caché del SDK: no se emite (la interfaz no lee la caché del SDK).
        case ignoreFromCache
        /// Con escrituras pendientes: imposible, la mensajería no usa escrituras encolables (§6.1).
        case ignorePendingWrites
    }

    static func disposition(isFromCache: Bool, hasPendingWrites: Bool) -> SnapshotDisposition {
        if hasPendingWrites { return .ignorePendingWrites }
        if isFromCache { return .ignoreFromCache }
        return .accept
    }

    /// Instantánea del listener sin tipos de Firebase (para el tratamiento único y sus pruebas).
    struct Snapshot {
        let isFromCache: Bool
        let hasPendingWrites: Bool
        let documents: [(id: String, data: [String: Any])]
    }

    /// **Tratamiento único de cada instantánea** (§16.2): los mensajes que se emiten, o `nil` si
    /// la instantánea no se emite (caché del SDK o escrituras pendientes). Lo emitido se guarda en
    /// la caché propia por ID y mueve el cursor; lo no emitido no toca ni la caché ni el cursor.
    static func emission(for snapshot: Snapshot, in conversation: ConversationID) -> [ServerMessage]? {
        switch disposition(isFromCache: snapshot.isFromCache, hasPendingWrites: snapshot.hasPendingWrites) {
        case .accept:
            return snapshot.documents.compactMap { message(id: $0.id, conversationID: conversation, data: $0.data) }
        case .ignoreFromCache, .ignorePendingWrites:
            return nil
        }
    }
}

/// Reintentos internos de las transacciones del SDK (seguimiento de C3): cuántas veces se ejecutó
/// el cuerpo de cada transacción. 1 = sin reintentos por contención. Sin datos personales.
public final class FirestoreTransactionMetrics: Sendable {
    public static let shared = FirestoreTransactionMetrics()
    private let runs = Mutex<[String: [Int]]>([:])

    public func record(_ operation: String, runs count: Int) {
        runs.withLock { $0[operation, default: []].append(count) }
    }

    /// Por operación: número de transacciones y ejecuciones del cuerpo.
    public func snapshot() -> [String: [Int]] { runs.withLock { $0 } }

    public func reset() { runs.withLock { $0 = [:] } }

    /// Resumen legible: «operación: N transacciones, M ejecuciones (máx. K)».
    public func summary() -> String {
        snapshot().sorted { $0.key < $1.key }.map { operation, counts in
            "\(operation): \(counts.count) transacciones, \(counts.reduce(0, +)) ejecuciones del cuerpo (máx. \(counts.max() ?? 0))"
        }.joined(separator: " · ")
    }
}

/// Operaciones de Firestore observadas por el cliente (C4 · revisión del consumo, SPEC §8): peticiones,
/// documentos leídos y escrituras por operación. Las lecturas que hacen las reglas (`get`/`exists`) no
/// se ven desde el cliente: se estiman aparte (≈ 2 por petición de mensajería). Sin datos personales.
public final class FirestoreOperationMetrics: Sendable {
    public struct Counts: Equatable, Sendable, CustomStringConvertible {
        public var requests = 0
        public var documentReads = 0
        public var writes = 0
        public var description: String { "\(requests) peticiones · \(documentReads) lecturas · \(writes) escrituras" }
    }

    public static let shared = FirestoreOperationMetrics()
    public init() {}
    private let counts = Mutex<[String: Counts]>([:])

    public func record(_ operation: String, requests: Int = 0, reads: Int = 0, writes: Int = 0) {
        counts.withLock { all in
            var current = all[operation] ?? Counts()
            current.requests += requests
            current.documentReads += reads
            current.writes += writes
            all[operation] = current
        }
    }

    public func snapshot() -> [String: Counts] { counts.withLock { $0 } }
    public func reset() { counts.withLock { $0 = [:] } }
}

/// Contador que se puede capturar en el cuerpo de una transacción (se ejecuta en otra cola).
final class TransactionRunCounter: Sendable {
    private let count = Mutex(0)
    func increment() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}

extension QSymMessaging.ServerTimestamp {
    init(_ timestamp: Timestamp) { self.init(seconds: timestamp.seconds, nanos: timestamp.nanoseconds) }
    var firestoreTimestamp: Timestamp { Timestamp(seconds: seconds, nanoseconds: nanos) }
}

/// `MessageRepository` sobre Cloud Firestore (C2).
///
/// - `store` es **siempre una transacción** (§6.1): Firestore no la encola sin conexión, así que el
///   SDK nunca tiene mensajes pendientes. Lee antes de crear:
///   - si el ID existe con el mismo remitente y los mismos **bytes UTF-8** → `alreadyStored`;
///   - si existe con otro contenido → `idCollision` (definitivo);
///   - si no existe, lo crea con `createdAt = serverTimestamp()`.
///   Después relee del servidor para obtener la hora confirmada: sin ella no hay recibo.
/// - Las páginas leen con `source: .server` y el orden `(createdAt, __name__)`.
/// - `live` solo emite instantáneas del servidor (`isFromCache == false`).
public final class FirestoreMessageRepository: MessageRepository, @unchecked Sendable {
    /// Tiempo límite por intento (§6.2).
    public static let defaultStoreTimeout: Duration = .seconds(20)
    /// Reintentos de la transacción ante contención (§15 P2).
    static let maxTransactionAttempts = 5

    private static let log = Logger(subsystem: "com.lfaz.qsym", category: "messaging")

    private let db: Firestore
    private let storeTimeout: Duration
    private let readTimeout: Duration
    private let network: any NetworkPathStatusProviding
    private let metrics: FirestoreOperationMetrics

    public convenience init(
        services: FirebaseServices,
        storeTimeout: Duration = FirestoreMessageRepository.defaultStoreTimeout,
        readTimeout: Duration = FirebaseIdentityRepository.defaultOperationTimeout,
        network: any NetworkPathStatusProviding = NetworkPathStatus.shared,
        metrics: FirestoreOperationMetrics = .shared
    ) {
        self.init(firestore: services.firestore, storeTimeout: storeTimeout, readTimeout: readTimeout, network: network, metrics: metrics)
    }

    init(firestore: Firestore, storeTimeout: Duration, readTimeout: Duration, network: any NetworkPathStatusProviding, metrics: FirestoreOperationMetrics = .shared) {
        self.db = firestore
        self.storeTimeout = storeTimeout
        self.readTimeout = readTimeout
        self.network = network
        self.metrics = metrics
    }

    private func collection(_ id: ConversationID) -> CollectionReference {
        db.collection(FirestoreConversationSchema.conversations).document(id.rawValue).collection(FirestoreMessageSchema.messages)
    }

    // MARK: Envío

    public func store(_ message: OutgoingMessage) async throws(MessagingError) -> StoreReceipt {
        // Comprobación local previa: el remitente debe ser miembro de la conversación canónica.
        guard let members = DirectConversationID.members(of: message.conversationID),
              message.senderID == members.0 || message.senderID == members.1
        else { throw .notAllowed }

        let ref = collection(message.conversationID).document(message.id.rawValue)
        let database = db
        let sender = message.senderID.rawValue
        let body = message.body.text
        let bodyBytes = message.body.utf8Bytes
        let clientCreatedAt = Timestamp(date: message.clientCreatedAt)
        let metrics = self.metrics
        let runs = TransactionRunCounter()

        // 1–2. Transacción: leer y, solo si no existe, crear. Ejecutarla varias veces no cambia nada.
        let alreadyStored: Bool = try await withTimeout(storeTimeout, onTimeout: .outcomeUnknown) {
            let options = TransactionOptions()
            options.maxAttempts = Self.maxTransactionAttempts
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, any Error>) in
                database.runTransaction(with: options, block: { transaction, errorPointer -> Any? in
                    runs.increment()
                    metrics.record("store · lectura en la transacción", requests: 1, reads: 1)
                    do {
                        let snapshot = try transaction.getDocument(ref)
                        if snapshot.exists {
                            // §15 P4: comparación EXACTA de bytes UTF-8, nunca `==` entre String.
                            guard let data = snapshot.data(),
                                  data["senderId"] as? String == sender,
                                  let stored = data["body"] as? String, Array(stored.utf8) == bodyBytes
                            else {
                                errorPointer?.pointee = ConversationTransactionFailure.idCollision.nsError
                                return nil
                            }
                            return NSNumber(value: true)
                        }
                        transaction.setData(
                            ["senderId": sender, "body": body, "clientCreatedAt": clientCreatedAt, "createdAt": FieldValue.serverTimestamp()],
                            forDocument: ref
                        )
                        return NSNumber(value: false)
                    } catch let error as NSError {
                        errorPointer?.pointee = error
                        return nil
                    }
                }, completion: { result, error in
                    FirestoreTransactionMetrics.shared.record("storeMessage", runs: runs.value)
                    let existed = (result as? NSNumber)?.boolValue ?? false
                    if error == nil, !existed { metrics.record("store · confirmación", requests: 1, writes: 1) }
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: existed) }
                })
            }
        }

        // 3. Hora confirmada, leída del servidor. 4. Si falla, el resultado es desconocido: el
        //    siguiente intento con el mismo ID lo resuelve por el paso 1.
        let stored: StoredFields
        do throws(MessagingError) {
            stored = try await withTimeout(readTimeout, onTimeout: .outcomeUnknown) {
                let snapshot = try await ref.getDocument(source: .server)
                metrics.record("store · relectura del servidor", requests: 1, reads: 1)
                guard snapshot.exists, let data = snapshot.data() else { return StoredFields(sender: nil, bytes: [], createdAt: nil) }
                return StoredFields(
                    sender: data["senderId"] as? String,
                    bytes: Array(((data["body"] as? String) ?? "").utf8),
                    createdAt: (data["createdAt"] as? Timestamp).map { QSymMessaging.ServerTimestamp($0) }
                )
            }
        } catch {
            throw error == .notAllowed ? .notAllowed : .outcomeUnknown
        }
        guard let createdAt = stored.createdAt else { throw .outcomeUnknown }
        guard stored.sender == sender, stored.bytes == bodyBytes else { throw .idCollision }
        return StoreReceipt(outcome: alreadyStored ? .alreadyStored : .stored, serverCreatedAt: createdAt)
    }

    private struct StoredFields: Sendable {
        let sender: String?
        let bytes: [UInt8]
        let createdAt: QSymMessaging.ServerTimestamp?
    }

    // MARK: Páginas

    public func page(in id: ConversationID, after: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        var query = collection(id).order(by: "createdAt").order(by: FieldPath.documentID())
        if let after { query = query.start(after: [after.serverCreatedAt.firestoreTimestamp, after.messageID.rawValue]) }
        return try await fetch(query.limit(to: limit + 1), in: id, limit: limit, reversed: false)
    }

    public func page(in id: ConversationID, before: MessageCursor?, limit: Int) async throws(MessagingError) -> MessagePage {
        var query = collection(id).order(by: "createdAt", descending: true).order(by: FieldPath.documentID(), descending: true)
        if let before { query = query.start(after: [before.serverCreatedAt.firestoreTimestamp, before.messageID.rawValue]) }
        return try await fetch(query.limit(to: limit + 1), in: id, limit: limit, reversed: true)
    }

    private func fetch(_ query: Query, in id: ConversationID, limit: Int, reversed: Bool) async throws(MessagingError) -> MessagePage {
        let metrics = self.metrics
        let (messages, rawCount): ([ServerMessage], Int) = try await withTimeout(readTimeout, onTimeout: .transient) {
            let snapshot = try await query.getDocuments(source: .server)
            // Una consulta sin resultados cuenta 1 lectura (§8).
            metrics.record(reversed ? "página de historial" : "página de puesta al día", requests: 1, reads: max(1, snapshot.documents.count))
            let documents = snapshot.documents.prefix(limit)
            let parsed = documents.compactMap { FirestoreMessageSchema.message(id: $0.documentID, conversationID: id, data: $0.data()) }
            return (parsed, snapshot.documents.count)
        }
        return MessagePage(messages: reversed ? messages.reversed() : messages, isComplete: rawCount <= limit)
    }

    // MARK: En vivo

    public func live(in id: ConversationID, after: MessageCursor?) -> MessagingStream<[ServerMessage]> {
        let (stream, continuation) = MessagingStream<[ServerMessage]>.makeStream()
        let metrics = self.metrics
        let network = self.network
        var query = collection(id).order(by: "createdAt").order(by: FieldPath.documentID())
        if let after { query = query.start(after: [after.serverCreatedAt.firestoreTimestamp, after.messageID.rawValue]) }
        // Con cambios de metadatos: si la caché del SDK coincide con el servidor, la confirmación
        // del servidor solo cambia `isFromCache`, y sin esta opción no llegaría nunca.
        metrics.record("en vivo · escucha", requests: 1)
        let serverSnapshots = TransactionRunCounter()
        // I-8: la terminación del flujo nunca retira el listener en su propio hilo (ver
        // `LiveListenerLifecycle`). Se instala antes de crear el listener para cubrir también
        // una terminación temprana.
        let lifecycle = LiveListenerLifecycle()
        continuation.onTermination = { _ in lifecycle.terminate() }
        let registration = query.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
            if let error {
                // Callback tardío tras terminar el flujo: no se entrega nada.
                guard !lifecycle.isTerminated else { return }
                continuation.yield(.failure(FirestoreConversationRepository.map(error, networkAvailable: network.isSatisfied)))
                continuation.finish()
                return
            }
            guard let snapshot else { return }
            if !snapshot.metadata.isFromCache {
                // Documentos nuevos o cambiados que llegan del servidor; la primera respuesta vacía cuenta 1.
                let changed = snapshot.documentChanges(includeMetadataChanges: false).count
                let first = serverSnapshots.value == 0
                serverSnapshots.increment()
                metrics.record("en vivo · entregas", reads: first ? max(1, changed) : changed)
            }
            let plain = FirestoreMessageSchema.Snapshot(
                isFromCache: snapshot.metadata.isFromCache,
                hasPendingWrites: snapshot.metadata.hasPendingWrites,
                documents: snapshot.documents.map { (id: $0.documentID, data: $0.data()) }
            )
            if plain.hasPendingWrites {
                Self.log.error("Instantánea de mensajes con escrituras pendientes: la mensajería no debe encolar escrituras")
            }
            // Callback tardío tras terminar el flujo: no se entrega nada. Si la terminación ocurre
            // justo después de esta comprobación, `yield` sobre un flujo terminado no tiene efecto
            // y la terminación ya no espera a Firestore, así que no hay bloqueo.
            if let messages = FirestoreMessageSchema.emission(for: plain, in: id), !lifecycle.isTerminated {
                continuation.yield(.success(messages))
            }
        }
        let box = MessageRegistrationBox(registration)
        lifecycle.attach { box.registration.remove() }
        return stream
    }

    // MARK: Auxiliares

    private func withTimeout<T: Sendable>(
        _ timeout: Duration,
        onTimeout: MessagingError,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws(MessagingError) -> T {
        do {
            return try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await operation() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw MessageTimeout()
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw MessageTimeout() }
                return first
            }
        } catch is MessageTimeout {
            throw onTimeout
        } catch {
            throw FirestoreConversationRepository.map(error, networkAvailable: network.isSatisfied)
        }
    }
}

private struct MessageTimeout: Error {}

/// `ListenerRegistration` no es `Sendable`; solo se usa para retirarlo al terminar el flujo.
private final class MessageRegistrationBox: @unchecked Sendable {
    let registration: any ListenerRegistration
    init(_ registration: any ListenerRegistration) { self.registration = registration }
}

/// I-8 · Ciclo de vida de una escucha en vivo: retirada del listener fuera del hilo que termina el flujo.
///
/// `onTermination` se ejecuta durante la cancelación de la tarea consumidora, con el cerrojo de
/// estado de esa tarea tomado. Si ahí se llamara a `ListenerRegistration.remove()` (que espera un
/// mutex de Firestore) mientras el callback del listener, con ese mutex tomado, entrega un lote con
/// `yield` (que necesita el cerrojo de la tarea), los dos hilos se esperarían para siempre
/// (I3-COMPARATIVE-001-C5 §18.4). Por eso la retirada se programa en una cola serie propia.
///
/// Garantías:
/// - la retirada se ejecuta **exactamente una vez**, aunque el flujo termine varias veces, en
///   paralelo o antes de que el listener esté registrado;
/// - `terminate()` no ejecuta la retirada en el hilo que llama ni espera a que termine;
/// - tras terminar, `isTerminated` permite descartar los callbacks tardíos;
/// - cada flujo tiene su propio ciclo de vida: solo comparten la cola de retirada.
final class LiveListenerLifecycle: Sendable {
    static let releaseQueue = DispatchQueue(label: "com.lfaz.qsym.messages.listener-release", qos: .utility)

    private struct State {
        var release: (@Sendable () -> Void)?
        var terminated = false
    }

    private let state = Mutex(State())
    private let queue: DispatchQueue

    init(releaseQueue: DispatchQueue = LiveListenerLifecycle.releaseQueue) { queue = releaseQueue }

    var isTerminated: Bool { state.withLock { $0.terminated } }

    /// Registra la retirada del listener (una vez por ciclo de vida). Si el flujo ya terminó, la programa enseguida.
    func attach(_ release: @escaping @Sendable () -> Void) {
        let alreadyTerminated = state.withLock { state -> Bool in
            if state.terminated { return true }
            state.release = release
            return false
        }
        if alreadyTerminated { queue.async(execute: release) }
    }

    /// Termina el ciclo de vida. Solo la primera llamada tiene efecto; nunca bloquea.
    func terminate() {
        let release = state.withLock { state -> (@Sendable () -> Void)? in
            guard !state.terminated else { return nil }
            state.terminated = true
            defer { state.release = nil }
            return state.release
        }
        if let release { queue.async(execute: release) }
    }
}
