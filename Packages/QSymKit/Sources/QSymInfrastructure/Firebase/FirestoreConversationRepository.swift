@preconcurrency import FirebaseFirestore
import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Esquema de `conversations` (SPEC-001-C §4.1). Debe coincidir con el borrador de reglas
/// `firebase/drafts/001-c/firestore.rules`.
///
/// | Colección | ID | Campos | Acceso |
/// | --- | --- | --- | --- |
/// | `conversations` | `dm1_<m0>_<m1>` | `members` [m0, m1], `createdBy`, `createdAt` | Solo sus dos miembros |
public enum FirestoreConversationSchema {
    public static let conversations = "conversations"
    static let fields: Set<String> = ["members", "createdBy", "createdAt"]

    static func conversation(id: String, data: [String: Any]?) throws(MessagingError) -> DirectConversation {
        guard let data, Set(data.keys) == fields,
              let rawMembers = data["members"] as? [String], rawMembers.count == 2,
              let members = DirectConversationID.members(of: ConversationID(id)),
              [members.0.rawValue, members.1.rawValue] == rawMembers,
              let rawCreator = data["createdBy"] as? String, let creator = QSymID(rawCreator),
              creator == members.0 || creator == members.1
        else { throw .notAllowed }
        // Con `serverTimestamps: .estimate`, una hora aún sin confirmar llega estimada; nunca nula.
        let createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
        return DirectConversation(id: ConversationID(id), members: [members.0, members.1], createdBy: creator, createdAt: createdAt)
    }
}

/// `ConversationRepository` sobre Cloud Firestore (C1).
///
/// - La apertura es una **transacción**: lee la conversación y, solo si no existe, comprueba que la
///   otra identidad existe y la crea. Las transacciones necesitan servidor (nunca se encolan) y el
///   SDK las reintenta ante contención: dos aperturas simultáneas acaban en un único documento.
/// - Si aun así llegara un 403 al crear, se relee desde el servidor: si existe y me incluye, éxito.
/// - La lista es un listener de `members array-contains <me>`, ordenado por `createdAt` descendente
///   (índice compuesto de §7).
/// - Experimental (C1): cualquier identidad puede abrir una conversación con otra. En el futuro la
///   comunicación privada exigirá una Conexión autorizada.
public final class FirestoreConversationRepository: ConversationRepository, @unchecked Sendable {
    private let db: Firestore
    private let operationTimeout: Duration
    private let network: any NetworkPathStatusProviding
    private let metrics: FirestoreOperationMetrics

    public convenience init(
        services: FirebaseServices,
        operationTimeout: Duration = FirebaseIdentityRepository.defaultOperationTimeout,
        network: any NetworkPathStatusProviding = NetworkPathStatus.shared,
        metrics: FirestoreOperationMetrics = .shared
    ) {
        self.init(firestore: services.firestore, operationTimeout: operationTimeout, network: network, metrics: metrics)
    }

    init(firestore: Firestore, operationTimeout: Duration, network: any NetworkPathStatusProviding, metrics: FirestoreOperationMetrics = .shared) {
        self.db = firestore
        self.operationTimeout = operationTimeout
        self.network = network
        self.metrics = metrics
    }

    /// Reintentos de la transacción ante contención (§15 P2).
    static let maxTransactionAttempts = 5

    // MARK: Apertura

    public func openDirectConversation(me: QSymID, with other: QSymID) async throws(MessagingError) -> DirectConversation {
        let id = try DirectConversationID.make(me, other)
        let (low, high) = try DirectConversationID.ordered(me, other)
        let conversationRef = db.collection(FirestoreConversationSchema.conversations).document(id.rawValue)
        let otherProfileRef = db.collection(FirestoreIdentitySchema.profiles).document(other.rawValue)
        let database = db
        let meValue = me.rawValue
        let membersValue = [low.rawValue, high.rawValue]
        let runs = TransactionRunCounter()
        let created = TransactionRunCounter()
        let metrics = self.metrics

        do throws(MessagingError) {
            try await withTimeout {
                let options = TransactionOptions()
                options.maxAttempts = Self.maxTransactionAttempts
                // El SDK solo ofrece `runTransaction(with:block:completion:)` con opciones: se adapta a async.
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                database.runTransaction(with: options, block: { transaction, errorPointer -> Any? in
                    runs.increment()
                    do {
                        metrics.record("apertura · lecturas en la transacción", requests: 1, reads: 1)
                        if try transaction.getDocument(conversationRef).exists { return nil }
                        metrics.record("apertura · lecturas en la transacción", requests: 1, reads: 1)
                        guard try transaction.getDocument(otherProfileRef).exists else {
                            errorPointer?.pointee = ConversationTransactionFailure.participantNotFound.nsError
                            return nil
                        }
                        created.increment()
                        transaction.setData(
                            ["members": membersValue, "createdBy": meValue, "createdAt": FieldValue.serverTimestamp()],
                            forDocument: conversationRef
                        )
                        return nil
                    } catch let error as NSError {
                        errorPointer?.pointee = error
                        return nil
                    }
                }, completion: { _, error in
                    FirestoreTransactionMetrics.shared.record("openConversation", runs: runs.value)
                    if error == nil, created.value > 0 { metrics.record("apertura · creación", requests: 1, writes: 1) }
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
                }
            }
        } catch {
            guard error == .notAllowed else { throw error }
            // §4.3: un 403 al crear puede deberse a otra creación entre medias. Se relee del servidor:
            // si existe y me incluye, éxito; si no (tercero, o lectura también denegada), definitivo.
            if let existing = try? await readFromServer(conversationRef), existing.members.contains(me) { return existing }
            throw .notAllowed
        }

        // Relectura desde el servidor: se devuelve lo que realmente quedó guardado, con su hora.
        guard let stored = try await readFromServer(conversationRef) else { throw .outcomeUnknown }
        return stored
    }

    private func readFromServer(_ ref: DocumentReference) async throws(MessagingError) -> DirectConversation? {
        let metrics = self.metrics
        let box: SnapshotBox = try await withTimeout { SnapshotBox(try await ref.getDocument(source: .server)) }
        metrics.record("apertura · relectura del servidor", requests: 1, reads: 1)
        guard box.snapshot.exists else { return nil }
        return try FirestoreConversationSchema.conversation(id: ref.documentID, data: box.snapshot.data(with: .estimate))
    }

    // MARK: Lista

    public func conversations(of me: QSymID) -> MessagingStream<[DirectConversation]> {
        let (stream, continuation) = MessagingStream<[DirectConversation]>.makeStream()
        let network = self.network
        let query = db.collection(FirestoreConversationSchema.conversations)
            .whereField("members", arrayContains: me.rawValue)
            .order(by: "createdAt", descending: true)
        // Patrón de I-8 (autorizado por LF’AZ): la terminación del flujo nunca retira el listener en su
        // propio hilo (ver `LiveListenerLifecycle`, FirestoreMessageRepository.swift). Se instala antes de
        // crear el listener para cubrir también una terminación inmediata; la retirada ocurre una sola vez,
        // fuera de la cancelación, y los callbacks que lleguen después de terminar se descartan.
        let lifecycle = LiveListenerLifecycle()
        continuation.onTermination = { _ in lifecycle.terminate() }
        let registration = query.addSnapshotListener { snapshot, error in
            if let error {
                guard !lifecycle.isTerminated else { return }
                continuation.yield(.failure(Self.map(error, networkAvailable: network.isSatisfied)))
                continuation.finish()
                return
            }
            guard let snapshot else { return }
            var list: [DirectConversation] = []
            for document in snapshot.documents {
                guard let conversation = try? FirestoreConversationSchema.conversation(
                    id: document.documentID, data: document.data(with: .estimate)
                ), conversation.members.contains(me) else { continue }
                list.append(conversation)
            }
            guard !lifecycle.isTerminated else { return }
            continuation.yield(.success(list))
        }
        let box = RegistrationBox(registration)
        lifecycle.attach { box.registration.remove() }
        return stream
    }

    // MARK: Auxiliares

    private func withTimeout<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws(MessagingError) -> T {
        let timeout = operationTimeout
        do {
            return try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await operation() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw MessagingError.transient
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw MessagingError.transient }
                return first
            }
        } catch {
            throw Self.map(error, networkAvailable: network.isSatisfied)
        }
    }

    /// Clasificación única (§6.4). Un 403 es siempre definitivo.
    static func map(_ error: any Error, networkAvailable: Bool = true) -> MessagingError {
        if let messaging = error as? MessagingError { return messaging }
        if error is CancellationError { return .transient }
        let ns = error as NSError
        if ns.domain == ConversationTransactionFailure.domain, let failure = ConversationTransactionFailure(rawValue: ns.code) {
            return failure.messagingError
        }
        if ns.domain == FirestoreErrorDomain, let code = FirestoreErrorCode.Code(rawValue: ns.code) {
            switch code {
            case .permissionDenied: return .notAllowed
            case .unauthenticated: return .unauthenticated
            case .unavailable: return networkAvailable ? .transient : .offline
            case .deadlineExceeded, .aborted, .resourceExhausted, .internal, .cancelled: return .transient
            default: return .transient
            }
        }
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff: return .offline
            default: return networkAvailable ? .transient : .offline
            }
        }
        return .transient
    }
}

/// Fallos lógicos dentro de las transacciones de mensajería (conversaciones y mensajes),
/// transportados como NSError.
enum ConversationTransactionFailure: Int {
    case participantNotFound = 1
    case idCollision = 2

    static let domain = "com.lfaz.qsym.conversation.transaction"
    var nsError: NSError { NSError(domain: Self.domain, code: rawValue) }

    var messagingError: MessagingError {
        switch self {
        case .participantNotFound: .participantNotFound
        case .idCollision: .idCollision
        }
    }
}

/// `DocumentSnapshot` no es `Sendable`; se transporta entre tareas de forma controlada.
private struct SnapshotBox: @unchecked Sendable {
    let snapshot: DocumentSnapshot
    init(_ snapshot: DocumentSnapshot) { self.snapshot = snapshot }
}

/// `ListenerRegistration` no es `Sendable`; solo se usa para retirarlo al terminar el flujo.
private final class RegistrationBox: @unchecked Sendable {
    let registration: any ListenerRegistration
    init(_ registration: any ListenerRegistration) { self.registration = registration }
}
