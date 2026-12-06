@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseFirestore
import Foundation
import QSymIdentity

/// `IdentityRepository` sobre Firebase Anonymous Authentication y Cloud Firestore.
///
/// - La creación es una transacción: lee `accounts/{uid}`, `usernames/{username}` y
///   `profiles/{qsymId}`, y escribe los tres documentos juntos. Las reglas de
///   seguridad verifican la coherencia cruzada con `getAfter()`.
/// - Nunca crea una identidad si la restauración no se ha resuelto: cualquier error
///   de lectura se propaga y no se escribe nada.
/// - Cada operación de red tiene un tiempo máximo (`operationTimeout`).
/// - Sin servidor, la restauración usa la caché persistente de Firestore
///   (`.cachedIdentity`) siempre que exista la sesión de Auth en el llavero.
/// - El UID de Firebase solo aparece como ID de `accounts/{uid}`, legible
///   únicamente por su propietario.
public final class FirebaseIdentityRepository: IdentityRepository, @unchecked Sendable {
    private let auth: Auth
    private let db: Firestore
    private let generator: QSymIDGenerator
    private let operationTimeout: Duration
    private let network: any NetworkPathStatusProviding

    public convenience init(
        services: FirebaseServices,
        generator: QSymIDGenerator = QSymIDGenerator(),
        operationTimeout: Duration = FirebaseIdentityRepository.defaultOperationTimeout,
        network: any NetworkPathStatusProviding = NetworkPathStatus.shared
    ) {
        self.init(auth: services.auth, firestore: services.firestore, generator: generator, operationTimeout: operationTimeout, network: network)
    }

    init(auth: Auth, firestore: Firestore, generator: QSymIDGenerator, operationTimeout: Duration, network: any NetworkPathStatusProviding) {
        self.auth = auth
        self.db = firestore
        self.generator = generator
        self.operationTimeout = operationTimeout
        self.network = network
    }

    /// Tiempo máximo por operación de red: 20 s. Se puede ajustar con `QSYM_OPERATION_TIMEOUT_SECONDS`
    /// (la CI usa 60 s porque arranca en frío varios clientes a la vez contra el emulador).
    public static var defaultOperationTimeout: Duration {
        if let raw = ProcessInfo.processInfo.environment["QSYM_OPERATION_TIMEOUT_SECONDS"], let seconds = Int(raw), (1...300).contains(seconds) {
            return .seconds(seconds)
        }
        return .seconds(20)
    }

    // MARK: Restauración

    public func restoreSession() async throws(IdentityError) -> SessionRestoration {
        // La sesión de Auth se carga del llavero sin red.
        guard let uid = auth.currentUser?.uid else { return .noSession }
        do {
            return try await restore(uid: uid, source: .server)
        } catch {
            guard Self.isConnectivity(error) else { throw error }
            // Sin servidor: se intenta la caché persistente. Si tampoco está, el estado queda sin resolver.
            guard case .identity(let profile)? = try? await restore(uid: uid, source: .cache) else { throw error }
            return .cachedIdentity(profile)
        }
    }

    private func restore(uid: String, source: FirestoreSource) async throws(IdentityError) -> SessionRestoration {
        let accountRef = db.collection(FirestoreIdentitySchema.accounts).document(uid)
        let account = try await read(accountRef, source: source)
        guard account.exists else {
            // Desde la caché, «no existe» no es concluyente.
            if source == .cache { throw .temporarilyUnavailable }
            return .authenticatedWithoutIdentity
        }
        guard let data = account.data(),
              Set(data.keys) == ["qsymId", "createdAt"],
              let rawID = data["qsymId"] as? String, let qsymID = QSymID(rawID)
        else { throw .incompleteRecord }
        let snapshot = try await read(db.collection(FirestoreIdentitySchema.profiles).document(qsymID.rawValue), source: source)
        guard snapshot.exists else {
            if source == .cache { throw .temporarilyUnavailable }
            throw .incompleteRecord
        }
        return .identity(try FirestoreIdentitySchema.profile(from: snapshot.data(with: .estimate), id: qsymID.rawValue))
    }

    // MARK: Creación atómica

    public func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile {
        let uid = try await ensureAnonymousSession()

        // Candidatos de QSym ID generados fuera de la transacción (el bloque puede repetirse).
        var candidates: [String] = []
        do {
            for _ in 0..<FirestoreIdentitySchema.maxIDAttempts { candidates.append(try generator.next().rawValue) }
        } catch {
            throw .randomGenerationFailed
        }

        let accountRef = db.collection(FirestoreIdentitySchema.accounts).document(uid)
        let usernameRef = db.collection(FirestoreIdentitySchema.usernames).document(username.rawValue)
        let profiles = db.collection(FirestoreIdentitySchema.profiles)
        let usernameValue = username.rawValue
        let displayNameValue = displayName.rawValue
        let ids = candidates
        let database = db

        let chosenID: String = try await withTimeout {
            let result = try await database.runTransaction { transaction, errorPointer -> Any? in
                do {
                    if try transaction.getDocument(accountRef).exists {
                        errorPointer?.pointee = IdentityTransactionFailure.alreadyHasIdentity.nsError
                        return nil
                    }
                    if try transaction.getDocument(usernameRef).exists {
                        errorPointer?.pointee = IdentityTransactionFailure.usernameTaken.nsError
                        return nil
                    }
                    var free: String?
                    for id in ids {
                        let taken = try transaction.getDocument(profiles.document(id)).exists
                        if !taken {
                            free = id
                            break
                        }
                    }
                    guard let id = free else {
                        errorPointer?.pointee = IdentityTransactionFailure.idCollisionExhausted.nsError
                        return nil
                    }
                    let createdAt = FieldValue.serverTimestamp()
                    transaction.setData(["qsymId": id, "createdAt": createdAt], forDocument: accountRef)
                    transaction.setData(
                        ["qsymId": id, "username": usernameValue, "displayName": displayNameValue, "createdAt": createdAt],
                        forDocument: profiles.document(id)
                    )
                    transaction.setData(["qsymId": id], forDocument: usernameRef)
                    return id
                } catch let error as NSError {
                    errorPointer?.pointee = error
                    return nil
                }
            }
            guard let id = result as? String else { throw IdentityError.unexpected("La transacción no devolvió un QSym ID") }
            return id
        }

        // Relectura desde el servidor: se devuelve lo que realmente quedó guardado.
        let snapshot = try await read(profiles.document(chosenID), source: .server)
        return try FirestoreIdentitySchema.profile(from: snapshot.data(with: .estimate), id: chosenID)
    }

    // MARK: Búsqueda exacta

    public func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile? {
        let id: String
        switch query {
        case .qsymID(let qsymID):
            id = qsymID.rawValue
        case .username(let username):
            let reservation = try await read(db.collection(FirestoreIdentitySchema.usernames).document(username.rawValue), source: .server)
            guard reservation.exists else { return nil }
            guard let data = reservation.data(), Set(data.keys) == ["qsymId"], let raw = data["qsymId"] as? String, QSymID(raw) != nil else {
                throw .incompleteRecord
            }
            id = raw
        }
        let snapshot = try await read(db.collection(FirestoreIdentitySchema.profiles).document(id), source: .server)
        guard snapshot.exists else {
            if case .username = query { throw .incompleteRecord }
            return nil
        }
        return try FirestoreIdentitySchema.profile(from: snapshot.data(with: .estimate), id: id)
    }

    // MARK: Auxiliares

    private func ensureAnonymousSession() async throws(IdentityError) -> String {
        if let uid = auth.currentUser?.uid { return uid }
        let auth = self.auth
        return try await withTimeout { try await auth.signInAnonymously().user.uid }
    }

    private func read(_ ref: DocumentReference, source: FirestoreSource) async throws(IdentityError) -> DocumentSnapshot {
        let box: SnapshotBox = try await withTimeout { SnapshotBox(try await ref.getDocument(source: source)) }
        return box.snapshot
    }

    /// Ejecuta la operación con el tiempo máximo configurado y traduce sus errores.
    private func withTimeout<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws(IdentityError) -> T {
        let timeout = operationTimeout
        do {
            return try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask { try await operation() }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw IdentityError.timedOut
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw IdentityError.timedOut }
                return first
            }
        } catch {
            if error is CancellationError { throw .cancelled }
            throw Self.map(error, networkAvailable: network.isSatisfied)
        }
    }

    static func isConnectivity(_ error: IdentityError) -> Bool {
        switch error {
        case .offline, .timedOut, .temporarilyUnavailable: true
        default: false
        }
    }

    /// Clasificación de errores:
    /// - `offline`: el dispositivo no tiene ruta de red, o el sistema lo indica (`NSURLErrorNotConnectedToInternet`).
    /// - `timedOut`: tiempo máximo agotado (propio, `deadlineExceeded` o `NSURLErrorTimedOut`).
    /// - `temporarilyUnavailable`: hay red, pero el servidor no responde o no está disponible.
    /// - `permissionDenied`: las reglas o Auth rechazan la operación.
    static func map(_ error: any Error, networkAvailable: Bool = true) -> IdentityError {
        if let identity = error as? IdentityError { return identity }
        let ns = error as NSError
        if let failure = IdentityTransactionFailure(error: ns) { return failure.identityError }
        if ns.domain == FirestoreErrorDomain, let code = FirestoreErrorCode.Code(rawValue: ns.code) {
            switch code {
            case .deadlineExceeded: return .timedOut
            case .unavailable, .aborted, .resourceExhausted, .cancelled: return networkAvailable ? .temporarilyUnavailable : .offline
            case .permissionDenied, .unauthenticated: return .permissionDenied
            default: return .unexpected("Firestore \(code.rawValue)")
            }
        }
        if ns.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: ns.code) {
            switch code {
            case .networkError:
                if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSURLErrorDomain {
                    return mapURL(underlying.code, networkAvailable: networkAvailable)
                }
                return networkAvailable ? .temporarilyUnavailable : .offline
            case .tooManyRequests, .internalError: return .temporarilyUnavailable
            case .operationNotAllowed, .adminRestrictedOperation: return .notSupported("La autenticación anónima")
            default: return .unexpected("Auth \(ns.code)")
            }
        }
        if ns.domain == NSURLErrorDomain { return mapURL(ns.code, networkAvailable: networkAvailable) }
        return .unexpected("\(ns.domain) \(ns.code)")
    }

    private static func mapURL(_ code: Int, networkAvailable: Bool) -> IdentityError {
        switch code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff: return .offline
        case NSURLErrorTimedOut: return .timedOut
        default: return networkAvailable ? .temporarilyUnavailable : .offline
        }
    }
}

/// `DocumentSnapshot` no es `Sendable`; se transporta entre tareas de forma controlada.
private struct SnapshotBox: @unchecked Sendable {
    let snapshot: DocumentSnapshot
    init(_ snapshot: DocumentSnapshot) { self.snapshot = snapshot }
}

/// Fallos lógicos dentro de la transacción, transportados como NSError.
enum IdentityTransactionFailure: Int {
    case alreadyHasIdentity = 1
    case usernameTaken = 2
    case idCollisionExhausted = 3

    static let domain = "com.lfaz.qsym.identity.transaction"

    var nsError: NSError { NSError(domain: Self.domain, code: rawValue) }

    init?(error: NSError) {
        guard error.domain == Self.domain else { return nil }
        self.init(rawValue: error.code)
    }

    var identityError: IdentityError {
        switch self {
        case .alreadyHasIdentity: .alreadyHasIdentity
        case .usernameTaken: .usernameTaken
        case .idCollisionExhausted: .idCollisionExhausted
        }
    }
}
