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
///   de lectura se propaga como `temporarilyUnavailable` y no se escribe nada.
/// - El UID de Firebase solo aparece como ID de `accounts/{uid}`, legible
///   únicamente por su propietario.
public final class FirebaseIdentityRepository: IdentityRepository, @unchecked Sendable {
    private let auth: Auth
    private let db: Firestore
    private let generator: QSymIDGenerator

    public convenience init(services: FirebaseServices, generator: QSymIDGenerator = QSymIDGenerator()) {
        self.init(auth: services.auth, firestore: services.firestore, generator: generator)
    }

    init(auth: Auth, firestore: Firestore, generator: QSymIDGenerator) {
        self.auth = auth
        self.db = firestore
        self.generator = generator
    }

    // MARK: Restauración

    public func restoreSession() async throws(IdentityError) -> SessionRestoration {
        guard let uid = auth.currentUser?.uid else { return .noSession }
        let account: DocumentSnapshot
        do {
            account = try await db.collection(FirestoreIdentitySchema.accounts).document(uid).getDocument()
        } catch {
            throw Self.map(error)
        }
        guard account.exists else { return .authenticatedWithoutIdentity }
        guard let data = account.data(),
              Set(data.keys) == ["qsymId", "createdAt"],
              let rawID = data["qsymId"] as? String, let qsymID = QSymID(rawID)
        else { throw .incompleteRecord }
        do {
            let snapshot = try await db.collection(FirestoreIdentitySchema.profiles).document(qsymID.rawValue).getDocument()
            guard snapshot.exists else { throw IdentityError.incompleteRecord }
            return .identity(try FirestoreIdentitySchema.profile(from: snapshot.data(serverTimestampBehavior: .estimate), id: qsymID.rawValue))
        } catch let error as IdentityError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: Creación atómica

    public func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile {
        let uid = try await ensureAnonymousSession()

        // Candidatos de QSym ID generados fuera de la transacción (el bloque de la transacción puede repetirse).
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

        let chosenID: String
        do {
            let result = try await db.runTransaction { transaction, errorPointer -> Any? in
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
            chosenID = id
        } catch let error as IdentityError {
            throw error
        } catch {
            throw Self.map(error)
        }

        // Relectura desde el servidor: se devuelve lo que realmente quedó guardado.
        do {
            let snapshot = try await profiles.document(chosenID).getDocument(source: .server)
            return try FirestoreIdentitySchema.profile(from: snapshot.data(serverTimestampBehavior: .estimate), id: chosenID)
        } catch let error as IdentityError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: Búsqueda exacta

    public func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile? {
        do {
            let id: String
            switch query {
            case .qsymID(let qsymID):
                id = qsymID.rawValue
            case .username(let username):
                let reservation = try await db.collection(FirestoreIdentitySchema.usernames).document(username.rawValue).getDocument(source: .server)
                guard reservation.exists else { return nil }
                guard let data = reservation.data(), Set(data.keys) == ["qsymId"], let raw = data["qsymId"] as? String, QSymID(raw) != nil else {
                    throw IdentityError.incompleteRecord
                }
                id = raw
            }
            let snapshot = try await db.collection(FirestoreIdentitySchema.profiles).document(id).getDocument(source: .server)
            guard snapshot.exists else {
                if case .username = query { throw IdentityError.incompleteRecord }
                return nil
            }
            return try FirestoreIdentitySchema.profile(from: snapshot.data(serverTimestampBehavior: .estimate), id: id)
        } catch let error as IdentityError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: Auxiliares

    private func ensureAnonymousSession() async throws(IdentityError) -> String {
        if let uid = auth.currentUser?.uid { return uid }
        do {
            return try await auth.signInAnonymously().user.uid
        } catch {
            throw Self.map(error)
        }
    }

    static func map(_ error: any Error) -> IdentityError {
        if let identity = error as? IdentityError { return identity }
        let ns = error as NSError
        if let failure = IdentityTransactionFailure(error: ns) { return failure.identityError }
        if ns.domain == FirestoreErrorDomain, let code = FirestoreErrorCode.Code(rawValue: ns.code) {
            switch code {
            case .unavailable, .deadlineExceeded, .aborted, .resourceExhausted, .cancelled: return .temporarilyUnavailable
            case .permissionDenied, .unauthenticated: return .permissionDenied
            default: return .unexpected("Firestore \(code.rawValue)")
            }
        }
        if ns.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: ns.code) {
            switch code {
            case .networkError, .tooManyRequests, .internalError: return .temporarilyUnavailable
            case .operationNotAllowed, .adminRestrictedOperation: return .notSupported("La autenticación anónima")
            default: return .unexpected("Auth \(ns.code)")
            }
        }
        if ns.domain == NSURLErrorDomain { return .temporarilyUnavailable }
        return .unexpected("\(ns.domain) \(ns.code)")
    }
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
