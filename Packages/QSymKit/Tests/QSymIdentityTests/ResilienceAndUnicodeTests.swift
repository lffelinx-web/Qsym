import QSymCore
import Testing
@testable import QSymIdentity

/// Repositorio programable para el decorador.
actor ScriptedRepository: IdentityRepository {
    var restores: [Result<SessionRestoration, IdentityError>]
    var creates: [Result<IdentityProfile, IdentityError>]
    var lookups: [Result<IdentityProfile?, IdentityError>]
    private(set) var createCalls = 0
    private(set) var restoreCalls = 0

    init(restores: [Result<SessionRestoration, IdentityError>] = [.success(.noSession)],
         creates: [Result<IdentityProfile, IdentityError>] = [],
         lookups: [Result<IdentityProfile?, IdentityError>] = [.success(nil)]) {
        self.restores = restores; self.creates = creates; self.lookups = lookups
    }

    private static func next<T>(_ list: inout [T]) -> T { list.count > 1 ? list.removeFirst() : list[0] }

    func restoreSession() async throws(IdentityError) -> SessionRestoration {
        restoreCalls += 1
        return try Self.next(&restores).get()
    }
    func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile {
        createCalls += 1
        return try Self.next(&creates).get()
    }
    func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile? {
        try Self.next(&lookups).get()
    }
}

private let fast = RetryPolicy(maxAttempts: 4, baseDelay: .milliseconds(1), maxDelay: .milliseconds(1), jitter: 0)
private let noSleep: @Sendable (Duration) async throws -> Void = { _ in }
private let profile = IdentityProfile(qsymID: QSymID("ABCDEFGHJKMNPQRS")!, username: try! Username("ada"), displayName: try! DisplayName("Ada"), createdAt: nil)

@Suite("ResilientIdentityRepository")
struct ResilientIdentityRepositoryTests {
    private func make(_ base: ScriptedRepository) -> ResilientIdentityRepository {
        ResilientIdentityRepository(base: base, policy: fast, sleep: noSleep)
    }

    @Test("La restauración reintenta errores transitorios y se recupera")
    func restoreRecovers() async throws {
        let base = ScriptedRepository(restores: [.failure(.offline), .failure(.timedOut), .success(.identity(profile))])
        #expect(try await make(base).restoreSession() == .identity(profile))
        #expect(await base.restoreCalls == 3)
    }

    @Test("La restauración no reintenta errores definitivos")
    func restoreFatal() async {
        let base = ScriptedRepository(restores: [.failure(.incompleteRecord)])
        await #expect(throws: IdentityError.incompleteRecord) { try await make(base).restoreSession() }
        #expect(await base.restoreCalls == 1)
    }

    @Test("Registro con respuesta perdida: se recupera la identidad ya creada sin repetir el registro")
    func uncertainCommitRecovered() async throws {
        // 1º intento: tiempo agotado (la transacción sí se confirmó). Reconciliación: la identidad existe.
        let base = ScriptedRepository(restores: [.success(.identity(profile))], creates: [.failure(.timedOut)])
        #expect(try await make(base).createIdentity(username: Username("ada"), displayName: DisplayName("Ada")) == profile)
        #expect(await base.createCalls == 1)
    }

    @Test("Registro interrumpido sin confirmar: se reintenta solo tras comprobar que no existe")
    func uncertainThenAbsentThenRetry() async throws {
        let base = ScriptedRepository(
            restores: [.success(.authenticatedWithoutIdentity)],
            creates: [.failure(.temporarilyUnavailable), .success(profile)]
        )
        #expect(try await make(base).createIdentity(username: Username("ada"), displayName: DisplayName("Ada")) == profile)
        #expect(await base.createCalls == 2)
        #expect(await base.restoreCalls == 1)
    }

    @Test("Sin poder confirmar el resultado: outcomeUnknown y sin registros adicionales")
    func outcomeUnknown() async {
        let base = ScriptedRepository(restores: [.failure(.offline)], creates: [.failure(.timedOut)])
        await #expect(throws: IdentityError.outcomeUnknown) {
            try await make(base).createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        }
        #expect(await base.createCalls == 1, "Mientras el resultado sea incierto no se vuelve a registrar")
    }

    @Test("Caída antes de llegar al servidor confirmada como ausente: se propaga el error transitorio")
    func absentAfterExhaustion() async {
        let base = ScriptedRepository(restores: [.success(.noSession)], creates: [.failure(.offline)])
        await #expect(throws: IdentityError.offline) {
            try await make(base).createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        }
        #expect(await base.createCalls == 4)
    }

    @Test("alreadyHasIdentity: se devuelve la identidad existente")
    func alreadyHasIdentity() async throws {
        let base = ScriptedRepository(restores: [.success(.identity(profile))], creates: [.failure(.alreadyHasIdentity)])
        #expect(try await make(base).createIdentity(username: Username("otra"), displayName: DisplayName("Otra")) == profile)
    }

    @Test("Nombre ocupado no se reintenta")
    func usernameTakenNotRetried() async {
        let base = ScriptedRepository(creates: [.failure(.usernameTaken)])
        await #expect(throws: IdentityError.usernameTaken) {
            try await make(base).createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        }
        #expect(await base.createCalls == 1)
    }

    @Test("Una identidad en caché no confirma un registro incierto")
    func cachedDoesNotConfirm() async {
        let base = ScriptedRepository(restores: [.success(.cachedIdentity(profile))], creates: [.failure(.timedOut)])
        await #expect(throws: IdentityError.outcomeUnknown) {
            try await make(base).createIdentity(username: Username("ada"), displayName: DisplayName("Ada"))
        }
    }
}

/// Política Unicode del nombre visible (debe coincidir con validDisplayName en las reglas).
@Suite("Política Unicode del nombre visible")
struct UnicodePolicyTests {
    @Test("Se aceptan y normalizan", arguments: [
        ("Ada", "Ada"), ("  Ada  Lovelace ", "Ada Lovelace"), ("Ada\tLovelace", "Ada Lovelace"),
        ("Ada\u{00A0}Lovelace", "Ada Lovelace"), ("Ada\u{3000}Lovelace", "Ada Lovelace"),
        ("Zoe\u{0308}", "Zoë"), ("李小龍", "李小龍"), ("Ada 👩‍💻", "Ada 👩‍💻"), ("Ada\u{200B}", "Ada\u{200B}"),
    ])
    func accepted(_ input: String, _ expected: String) throws {
        #expect(try DisplayName(input).rawValue == expected)
    }

    @Test("Se rechazan", arguments: [
        ("Ada\u{0007}", DisplayNameProblem.invalidCharacters), ("Ada\u{202E}nimda", .invalidCharacters),
        ("\u{2066}Ada", .invalidCharacters), ("Ada\u{200F}", .invalidCharacters), ("Ada\u{007F}", .invalidCharacters),
        ("Ada\u{061C}", .invalidCharacters), ("\u{061C}علي", .invalidCharacters), ("علي\u{061C}123", .invalidCharacters),
        ("", .empty), ("\u{2028}", .empty),
    ])
    func rejected(_ input: String, _ problem: DisplayNameProblem) {
        #expect(throws: IdentityError.invalidDisplayName(problem)) { try DisplayName(input) }
    }

    @Test("La lista explícita cubre exactamente la propiedad Unicode Bidi_Control")
    func bidiControlCoverage() {
        // Las reglas de Firestore usan la misma lista explícita (RE2 no garantiza \p{Bidi_Control}).
        let explicit = Set<UInt32>([0x061C, 0x200E, 0x200F]).union(0x202A...0x202E).union(0x2066...0x2069)
        var bidiControl = Set<UInt32>()
        for value in UInt32(0)...0x10FFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            if scalar.properties.isBidiControl { bidiControl.insert(value) }
            if explicit.contains(value) { #expect(DisplayName.isForbidden(scalar), "U+\(String(value, radix: 16, uppercase: true))") }
        }
        #expect(bidiControl == explicit)
    }

    @Test("Límite doble: 40 grafemas y 160 bytes UTF-8")
    func limits() throws {
        #expect(try DisplayName(String(repeating: "é", count: 40)).rawValue.utf8.count == 80)
        // 40 emoji de familia: 40 grafemas, pero 1000 bytes.
        #expect(throws: IdentityError.invalidDisplayName(.tooManyBytes)) { try DisplayName(String(repeating: "👨‍👩‍👧‍👦", count: 40)) }
        #expect(throws: IdentityError.invalidDisplayName(.tooLong)) { try DisplayName(String(repeating: "a", count: 41)) }
    }
}
