import FirebaseFirestore
import Foundation
import Testing
@testable import QSymIdentity
@testable import QSymInfrastructure

/// Clientes aislados (cada uno con su propia app Firebase y su propia sesión anónima).
enum Clients {
    static func make(_ name: String) throws -> FirebaseServices {
        let env = try BackendConfigurationResolver.resolve(
            environment: ["QSYM_BACKEND": "emulator"].merging(ProcessInfo.processInfo.environment) { own, _ in own },
            googleServiceInfoURL: nil
        )
        guard case .emulator(let endpoint) = env else { throw IdentityError.unexpected("sin emulador") }
        // I-20: medidas pasivas (inactivas sin QSYM_I20_TRACE). La primera es espera del Mutex + inicialización.
        let services = I20.measureSync("factory.makeIsolated.total") {
            FirebaseBootstrap.makeIsolatedEmulatorServices(name: name, endpoint: endpoint)
        }
        try I20.measureSync("factory.signOut") { try services.auth.signOut() }
        return services
    }

    /// Nombre de usuario único por ejecución (los datos del emulador persisten durante la ejecución).
    static func username(_ prefix: String) throws -> Username {
        let suffix = String((0..<8).map { _ in "abcdefghijkmnpqrstuvwxyz23456789".randomElement()! })
        return try Username("\(prefix)_\(suffix)")
    }

    static func randomBytes() -> [UInt8] { (0..<10).map { _ in UInt8.random(in: 0...255) } }
}

@Suite("QSym Identity (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct IdentityIntegrationTests {
    @Test("Dos identidades independientes: IDs distintos del UID y búsqueda cruzada")
    func twoIndependentIdentities() async throws {
        let a = try Clients.make("twoA"), b = try Clients.make("twoB")
        let repoA = FirebaseIdentityRepository(services: a), repoB = FirebaseIdentityRepository(services: b)
        let nameA = try Clients.username("alice"), nameB = try Clients.username("bob")

        let alice = try await I20.measure("createIdentity.total") { try await repoA.createIdentity(username: nameA, displayName: DisplayName("Alice")) }
        let bob = try await I20.measure("createIdentity.total") { try await repoB.createIdentity(username: nameB, displayName: DisplayName("Bob")) }

        let uidA = try #require(a.auth.currentUser?.uid), uidB = try #require(b.auth.currentUser?.uid)
        #expect(uidA != uidB)
        #expect(alice.qsymID != bob.qsymID)
        #expect(alice.qsymID.rawValue != uidA && bob.qsymID.rawValue != uidB, "El QSym ID es independiente del UID")
        #expect(alice.createdAt != nil)

        #expect(try await repoB.lookup(.username(nameA)) == alice)
        #expect(try await repoB.lookup(.qsymID(alice.qsymID)) == alice)
        #expect(try await repoA.lookup(.username(nameB)) == bob)
        #expect(try await repoA.lookup(.username(Clients.username("nobody"))) == nil)

        print("EVIDENCIA identidad A: \(alice.qsymID.formatted) \(alice.username.handle)")
        print("EVIDENCIA identidad B: \(bob.qsymID.formatted) \(bob.username.handle)")
    }

    @Test("Persistencia: una instancia nueva del repositorio restaura la misma identidad")
    func restoresSession() async throws {
        let a = try Clients.make("persist")
        let created = try await FirebaseIdentityRepository(services: a).createIdentity(username: Clients.username("keep"), displayName: DisplayName("Keep"))
        let uidBefore = a.auth.currentUser?.uid
        let restored = try await FirebaseIdentityRepository(services: a).restoreSession()
        #expect(restored == .identity(created))
        #expect(a.auth.currentUser?.uid == uidBefore)
    }

    @Test("Sesión sin identidad se distingue de ausencia de sesión")
    func authenticatedWithoutIdentity() async throws {
        let c = try Clients.make("noIdentity")
        let repo = FirebaseIdentityRepository(services: c)
        #expect(try await repo.restoreSession() == .noSession)
        _ = try await c.auth.signInAnonymously()
        #expect(try await repo.restoreSession() == .authenticatedWithoutIdentity)
    }

    @Test("Nunca se crea una segunda identidad para la misma sesión")
    func noSecondIdentity() async throws {
        let a = try Clients.make("second")
        let repo = FirebaseIdentityRepository(services: a)
        _ = try await repo.createIdentity(username: Clients.username("first"), displayName: DisplayName("First"))
        let other = try Clients.username("other")
        await #expect(throws: IdentityError.alreadyHasIdentity) {
            try await repo.createIdentity(username: other, displayName: DisplayName("Other"))
        }
        #expect(try await repo.lookup(.username(other)) == nil, "La transacción fallida no reserva nada")
    }

    @Test("Nombre de usuario ocupado: el segundo usuario recibe usernameTaken y queda sin identidad")
    func usernameTaken() async throws {
        let a = try Clients.make("takenA"), b = try Clients.make("takenB")
        let name = try Clients.username("dup")
        _ = try await FirebaseIdentityRepository(services: a).createIdentity(username: name, displayName: DisplayName("A"))
        let repoB = FirebaseIdentityRepository(services: b)
        await #expect(throws: IdentityError.usernameTaken) {
            try await repoB.createIdentity(username: name, displayName: DisplayName("B"))
        }
        #expect(try await repoB.restoreSession() == .authenticatedWithoutIdentity)
    }

    @Test("Concurrencia: dos usuarios reclaman el mismo nombre a la vez; solo uno lo obtiene")
    func concurrentSameUsername() async throws {
        for round in 0..<3 {
            let c = try Clients.make("raceC\(round)"), d = try Clients.make("raceD\(round)")
            let name = try Clients.username("race")
            let repoC = FirebaseIdentityRepository(services: c), repoD = FirebaseIdentityRepository(services: d)
            let displayC = try DisplayName("C"), displayD = try DisplayName("D")
            async let first = attempt { () async throws(IdentityError) -> IdentityProfile in
                try await repoC.createIdentity(username: name, displayName: displayC)
            }
            async let second = attempt { () async throws(IdentityError) -> IdentityProfile in
                try await repoD.createIdentity(username: name, displayName: displayD)
            }
            let results = await [first, second]
            let winners = results.compactMap { try? $0.get() }
            #expect(winners.count == 1, "Ronda \(round): exactamente un ganador")
            for case .failure(let error) in results {
                #expect(error == .usernameTaken || error == .permissionDenied, "Ronda \(round): \(error)")
            }
            let owner = try await repoC.lookup(.username(name))
            #expect(owner == winners.first)
            print("EVIDENCIA carrera \(round): ganador \(winners.first?.qsymID.formatted ?? "-"), perdedor \(results.compactMap { if case .failure(let e) = $0 { e } else { nil } })")
        }
    }

    @Test("Concurrencia: cinco registros simultáneos distintos producen cinco identidades únicas")
    func concurrentDistinct() async throws {
        let clients = try (0..<5).map { try Clients.make("multi\($0)") }
        let names = try (0..<5).map { _ in try Clients.username("multi") }
        let profiles = try await withThrowingTaskGroup(of: IdentityProfile.self) { group in
            for (client, name) in zip(clients, names) {
                group.addTask { try await FirebaseIdentityRepository(services: client).createIdentity(username: name, displayName: DisplayName("Multi")) }
            }
            return try await group.reduce(into: [IdentityProfile]()) { $0.append($1) }
        }
        #expect(profiles.count == 5)
        #expect(Set(profiles.map(\.qsymID)).count == 5)
        #expect(Set(profiles.map(\.username)) == Set(names))
    }

    @Test("Colisión de QSym ID: se usa el siguiente candidato")
    func qsymIDCollision() async throws {
        let taken = Clients.randomBytes(), fresh = Clients.randomBytes()
        let a = try Clients.make("collA"), e = try Clients.make("collE")
        let first = try await FirebaseIdentityRepository(services: a, generator: QSymIDGenerator(source: SequenceTestBytes([taken])))
            .createIdentity(username: Clients.username("coll"), displayName: DisplayName("A"))
        let second = try await FirebaseIdentityRepository(services: e, generator: QSymIDGenerator(source: SequenceTestBytes([taken, fresh])))
            .createIdentity(username: Clients.username("coll"), displayName: DisplayName("E"))
        #expect(first.qsymID == QSymID(bytes: taken))
        #expect(second.qsymID == QSymID(bytes: fresh))
    }

    @Test("Colisiones agotadas: error explícito y nada escrito")
    func collisionsExhausted() async throws {
        let taken = Clients.randomBytes()
        let a = try Clients.make("exhA"), e = try Clients.make("exhE")
        _ = try await FirebaseIdentityRepository(services: a, generator: QSymIDGenerator(source: SequenceTestBytes([taken])))
            .createIdentity(username: Clients.username("exh"), displayName: DisplayName("A"))
        let repoE = FirebaseIdentityRepository(services: e, generator: QSymIDGenerator(source: SequenceTestBytes([taken])))
        let name = try Clients.username("exh")
        await #expect(throws: IdentityError.idCollisionExhausted) {
            try await repoE.createIdentity(username: name, displayName: DisplayName("E"))
        }
        #expect(try await repoE.restoreSession() == .authenticatedWithoutIdentity)
        #expect(try await repoE.lookup(.username(name)) == nil)
    }

    @Test("Búsqueda sin sesión: rechazada por las reglas")
    func lookupRequiresAuth() async throws {
        let anon = try Clients.make("anonLookup")
        await #expect(throws: IdentityError.permissionDenied) {
            try await FirebaseIdentityRepository(services: anon).lookup(.username(Username("anyone")))
        }
    }
}

final class SequenceTestBytes: RandomByteSource, @unchecked Sendable {
    private var values: [[UInt8]]
    private let lock = NSLock()
    init(_ values: [[UInt8]]) { self.values = values }
    func bytes(count: Int) throws -> [UInt8] {
        lock.withLock { values.count > 1 ? values.removeFirst() : values[0] }
    }
}

/// Ejecuta una operación y captura su resultado tipado (para lanzarlas en paralelo).
func attempt(_ operation: () async throws(IdentityError) -> IdentityProfile) async -> Result<IdentityProfile, IdentityError> {
    do {
        return .success(try await operation())
    } catch {
        return .failure(error)
    }
}
