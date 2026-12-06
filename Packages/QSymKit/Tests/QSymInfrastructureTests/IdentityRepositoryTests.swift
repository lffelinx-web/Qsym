import FirebaseFirestore
import Foundation
import Testing
import QSymCore
@testable import QSymIdentity
@testable import QSymInfrastructure

/// Fuente de bytes que devuelve una secuencia fija (la última se repite).
final class SequenceBytes: RandomByteSource, @unchecked Sendable {
    private var values: [[UInt8]]
    private let lock = NSLock()
    init(_ values: [[UInt8]]) { self.values = values }
    func bytes(count: Int) throws -> [UInt8] {
        lock.withLock { values.count > 1 ? values.removeFirst() : values[0] }
    }
}

@Suite("InMemoryIdentityRepository")
struct InMemoryIdentityRepositoryTests {
    private let bytesA = [UInt8](repeating: 0x11, count: 10)
    private let bytesB = [UInt8](repeating: 0x22, count: 10)

    @Test("Sin sesión al inicio; crear y restaurar devuelven la misma identidad")
    func createAndRestore() async throws {
        let repo = InMemoryIdentityRepository()
        #expect(try await repo.restoreSession() == .noSession)
        let profile = try await repo.createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        #expect(try await repo.restoreSession() == .identity(profile))
    }

    @Test("Nunca crea una segunda identidad en la misma sesión")
    func noSecondIdentity() async throws {
        let repo = InMemoryIdentityRepository()
        _ = try await repo.createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        await #expect(throws: IdentityError.alreadyHasIdentity) {
            try await repo.createIdentity(username: Username("other"), displayName: DisplayName("Other"))
        }
        #expect(try await repo.lookup(.username(Username("other"))) == nil)
    }

    @Test("Nombre de usuario ocupado")
    func usernameTaken() async throws {
        let existing = IdentityProfile(qsymID: QSymID(bytes: bytesA), username: try Username("ada"), displayName: try DisplayName("Ada"), createdAt: nil)
        let repo = InMemoryIdentityRepository(seed: [existing])
        await #expect(throws: IdentityError.usernameTaken) {
            try await repo.createIdentity(username: Username("ADA"), displayName: DisplayName("Otra"))
        }
    }

    @Test("Colisión de QSym ID: se genera otro candidato")
    func idCollision() async throws {
        let existing = IdentityProfile(qsymID: QSymID(bytes: bytesA), username: try Username("ada"), displayName: try DisplayName("Ada"), createdAt: nil)
        let repo = InMemoryIdentityRepository(generator: QSymIDGenerator(source: SequenceBytes([bytesA, bytesB])), seed: [existing])
        let profile = try await repo.createIdentity(username: Username("bob"), displayName: DisplayName("Bob"))
        #expect(profile.qsymID == QSymID(bytes: bytesB))
    }

    @Test("Colisiones agotadas: error explícito y sin efectos")
    func collisionsExhausted() async throws {
        let existing = IdentityProfile(qsymID: QSymID(bytes: bytesA), username: try Username("ada"), displayName: try DisplayName("Ada"), createdAt: nil)
        let repo = InMemoryIdentityRepository(generator: QSymIDGenerator(source: SequenceBytes([bytesA])), seed: [existing])
        await #expect(throws: IdentityError.idCollisionExhausted) {
            try await repo.createIdentity(username: Username("bob"), displayName: DisplayName("Bob"))
        }
        #expect(try await repo.restoreSession() == .noSession)
        #expect(try await repo.lookup(.username(Username("bob"))) == nil)
    }

    @Test("Búsqueda exacta por usuario e ID")
    func lookup() async throws {
        let repo = InMemoryIdentityRepository()
        let profile = try await repo.createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        #expect(try await repo.lookup(.username(Username("ada"))) == profile)
        #expect(try await repo.lookup(.qsymID(profile.qsymID)) == profile)
        #expect(try await repo.lookup(.username(Username("adb"))) == nil)
    }

    @Test("IdentitySessionProvider refleja la identidad y no permite cerrar sesión")
    func sessionProvider() async throws {
        let repo = InMemoryIdentityRepository()
        let provider = IdentitySessionProvider(repository: repo)
        #expect(await provider.authenticationState() == .signedOut)
        let profile = try await repo.createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        #expect(await provider.authenticationState().session?.user.id == profile.qsymID.userID)
        await #expect(throws: QSymError.self) { try await provider.signOut() }
    }
}

@Suite("Esquema y errores de Firestore")
struct FirestoreIdentitySchemaTests {
    private let id = "ABCDEFGHJKMNPQRS"

    private func valid() -> [String: Any] {
        ["qsymId": id, "username": "ada", "displayName": "Ada", "createdAt": Timestamp(seconds: 1_800_000_000, nanoseconds: 0)]
    }

    @Test("Documento válido")
    func validDocument() throws {
        let profile = try FirestoreIdentitySchema.profile(from: valid(), id: id)
        #expect(profile.username.rawValue == "ada")
        #expect(profile.createdAt == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test("Documentos incompletos o manipulados se rechazan")
    func invalidDocuments() {
        var extra = valid(); extra["ownerUid"] = "x"
        var missing = valid(); missing.removeValue(forKey: "displayName")
        var otherID = valid(); otherID["qsymId"] = "ZZZZZZZZZZZZZZZZ"
        var badUsername = valid(); badUsername["username"] = "Ada"
        for data in [extra, missing, otherID, badUsername] {
            #expect(throws: IdentityError.incompleteRecord) { try FirestoreIdentitySchema.profile(from: data, id: id) }
        }
        #expect(throws: IdentityError.incompleteRecord) { try FirestoreIdentitySchema.profile(from: nil, id: id) }
    }

    @Test("Traducción de errores", arguments: [
        (FirestoreErrorCode.Code.unavailable.rawValue, IdentityError.temporarilyUnavailable),
        (FirestoreErrorCode.Code.deadlineExceeded.rawValue, IdentityError.timedOut), // 001-B3: taxonomía más precisa
        (FirestoreErrorCode.Code.permissionDenied.rawValue, IdentityError.permissionDenied),
    ])
    func mapping(code: Int, expected: IdentityError) {
        #expect(FirebaseIdentityRepository.map(NSError(domain: FirestoreErrorDomain, code: code)) == expected)
    }

    @Test("Los fallos lógicos de la transacción conservan su significado")
    func transactionFailures() {
        #expect(FirebaseIdentityRepository.map(IdentityTransactionFailure.usernameTaken.nsError) == .usernameTaken)
        #expect(FirebaseIdentityRepository.map(IdentityTransactionFailure.alreadyHasIdentity.nsError) == .alreadyHasIdentity)
        #expect(FirebaseIdentityRepository.map(URLError(.notConnectedToInternet)) == .offline) // 001-B3: taxonomía más precisa
    }
}

@Suite("Clasificación de errores de red (001-B3)")
struct NetworkErrorClassificationTests {
    @Test("Sin ruta de red: offline; con ruta: servidor no disponible")
    func pathDistinguishesOffline() {
        let unavailable = NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.Code.unavailable.rawValue)
        #expect(FirebaseIdentityRepository.map(unavailable, networkAvailable: false) == .offline)
        #expect(FirebaseIdentityRepository.map(unavailable, networkAvailable: true) == .temporarilyUnavailable)
    }

    @Test("Tiempos agotados", arguments: [
        NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.Code.deadlineExceeded.rawValue),
        NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut),
    ])
    func timeouts(_ error: NSError) {
        #expect(FirebaseIdentityRepository.map(error) == .timedOut)
    }

    @Test("Errores de Auth envuelven el error de red subyacente")
    func authNetwork() {
        let underlying = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)
        let auth = NSError(domain: "FIRAuthErrorDomain", code: 17020, userInfo: [NSUnderlyingErrorKey: underlying])
        #expect(FirebaseIdentityRepository.map(auth, networkAvailable: true) == .temporarilyUnavailable)
        #expect(FirebaseIdentityRepository.map(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)) == .offline)
    }

    @Test("Permisos denegados")
    func permission() {
        #expect(FirebaseIdentityRepository.map(NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.Code.permissionDenied.rawValue)) == .permissionDenied)
    }
}
