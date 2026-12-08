import Foundation
import Testing
@testable import QSymFeatures
@testable import QSymIdentity

/// Repositorio de prueba con resultados programables y registro de llamadas.
actor StubIdentityRepository: IdentityRepository {
    var restoreResults: [Result<SessionRestoration, IdentityError>]
    var createResult: Result<IdentityProfile, IdentityError>
    var lookupResult: Result<IdentityProfile?, IdentityError> = .success(nil)
    private(set) var createCalls = 0
    private(set) var restoreCalls = 0

    init(restore: [Result<SessionRestoration, IdentityError>], create: Result<IdentityProfile, IdentityError> = .failure(.unexpected("no"))) {
        restoreResults = restore
        createResult = create
    }

    func setLookup(_ result: Result<IdentityProfile?, IdentityError>) { lookupResult = result }

    func restoreSession() async throws(IdentityError) -> SessionRestoration {
        restoreCalls += 1
        let next = restoreResults.count > 1 ? restoreResults.removeFirst() : restoreResults[0]
        return try next.get()
    }

    func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile {
        createCalls += 1
        return try createResult.get()
    }

    func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile? {
        try lookupResult.get()
    }
}

func sampleProfile(_ name: String = "ada") -> IdentityProfile {
    IdentityProfile(qsymID: QSymID("ABCDEFGHJKMNPQRS")!, username: try! Username(name), displayName: try! DisplayName("Ada"), createdAt: nil)
}

@MainActor
@Suite("IdentityViewModel")
struct IdentityViewModelTests {
    @Test("Sin sesión: se ofrece crear la identidad")
    func noSession() async {
        let vm = IdentityViewModel(repository: StubIdentityRepository(restore: [.success(.noSession)]))
        await vm.start()
        #expect(vm.phase == .needsIdentity)
    }

    @Test("Con identidad: se restaura sin crear nada")
    func restores() async {
        let repo = StubIdentityRepository(restore: [.success(.identity(sampleProfile()))])
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        #expect(vm.phase == .ready(sampleProfile()))
        #expect(await repo.createCalls == 0)
    }

    @Test("Error transitorio al restaurar: estado no resuelto y creación bloqueada")
    func unresolvedBlocksCreation() async {
        let repo = StubIdentityRepository(restore: [.failure(.temporarilyUnavailable)], create: .success(sampleProfile()))
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        guard case .unresolved = vm.phase else { Issue.record("Se esperaba .unresolved"); return }
        vm.displayNameInput = "Ada"
        vm.usernameInput = "ada"
        #expect(vm.canSubmit == false)
        await vm.create()
        #expect(await repo.createCalls == 0)
    }

    @Test("Registro incompleto: nunca se crea otra identidad")
    func incompleteBlocksCreation() async {
        let repo = StubIdentityRepository(restore: [.failure(.incompleteRecord)], create: .success(sampleProfile()))
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        guard case .incomplete = vm.phase else { Issue.record("Se esperaba .incomplete"); return }
        vm.displayNameInput = "Ada"; vm.usernameInput = "ada"
        await vm.create()
        #expect(await repo.createCalls == 0)
    }

    @Test("Validación en vivo y vista previa normalizada")
    func liveValidation() async {
        let vm = IdentityViewModel(repository: StubIdentityRepository(restore: [.success(.noSession)]))
        await vm.start()
        vm.usernameInput = " @Ada_Love "
        #expect(vm.usernamePreview == "@ada_love")
        #expect(vm.usernameProblem == nil)
        #expect(vm.canSubmit == false) // falta el nombre visible
        vm.displayNameInput = "Ada"
        #expect(vm.canSubmit)
        vm.usernameInput = "admin"
        #expect(vm.usernameProblem != nil)
        #expect(vm.canSubmit == false)
    }

    @Test("Creación correcta lleva al perfil")
    func createSuccess() async {
        let repo = StubIdentityRepository(restore: [.success(.noSession)], create: .success(sampleProfile()))
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        vm.displayNameInput = "Ada"; vm.usernameInput = "ada"
        await vm.create()
        #expect(vm.phase == .ready(sampleProfile()))
        #expect(await repo.createCalls == 1)
    }

    @Test("Nombre ocupado: se informa y se puede corregir")
    func usernameTaken() async {
        let repo = StubIdentityRepository(restore: [.success(.noSession)], create: .failure(.usernameTaken))
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        vm.displayNameInput = "Ada"; vm.usernameInput = "ada"
        await vm.create()
        #expect(vm.phase == .needsIdentity)
        #expect(vm.submissionError == IdentityError.usernameTaken.errorDescription)
    }

    @Test("Si la sesión ya tenía identidad, se restaura en lugar de crear otra")
    func alreadyHasIdentity() async {
        let repo = StubIdentityRepository(restore: [.success(.noSession), .success(.identity(sampleProfile()))], create: .failure(.alreadyHasIdentity))
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        vm.displayNameInput = "Ada"; vm.usernameInput = "ada"
        await vm.create()
        #expect(vm.phase == .ready(sampleProfile()))
        #expect(await repo.createCalls == 1)
        #expect(await repo.restoreCalls == 2)
    }
}

@MainActor
@Suite("IdentitySearchViewModel")
struct IdentitySearchViewModelTests {
    @Test("Entrada inválida no consulta el repositorio")
    func invalid() async {
        let vm = IdentitySearchViewModel(repository: StubIdentityRepository(restore: [.success(.noSession)]))
        vm.query = "@a"
        await vm.search()
        guard case .invalid = vm.outcome else { Issue.record("Se esperaba .invalid"); return }
    }

    @Test("Encontrado, no encontrado y error")
    func outcomes() async {
        let repo = StubIdentityRepository(restore: [.success(.noSession)])
        let vm = IdentitySearchViewModel(repository: repo)
        vm.query = "@ada"

        await repo.setLookup(.success(sampleProfile()))
        await vm.search()
        #expect(vm.outcome == .found(sampleProfile()))

        await repo.setLookup(.success(nil))
        await vm.search()
        #expect(vm.outcome == .notFound)

        await repo.setLookup(.failure(.temporarilyUnavailable))
        await vm.search()
        guard case .failed = vm.outcome else { Issue.record("Se esperaba .failed"); return }
    }
}

@MainActor
@Suite("IdentityViewModel · resiliencia (001-B3)")
struct IdentityViewModelResilienceTests {
    @Test("Identidad desde caché: se muestra el perfil sin confirmar y nunca el formulario")
    func cached() async {
        let repo = StubIdentityRepository(restore: [.success(.cachedIdentity(sampleProfile())), .success(.identity(sampleProfile()))])
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        #expect(vm.phase == .ready(sampleProfile()))
        #expect(vm.isConfirmedWithServer == false)
        await vm.start() // reconexión
        #expect(vm.isConfirmedWithServer)
        #expect(await repo.createCalls == 0)
    }

    @Test("Resultado incierto del registro: se bloquea la creación")
    func outcomeUnknownBlocks() async {
        let repo = StubIdentityRepository(restore: [.success(.noSession)], create: .failure(.outcomeUnknown))
        let vm = IdentityViewModel(repository: repo)
        await vm.start()
        vm.displayNameInput = "Ada"; vm.usernameInput = "ada"
        await vm.create()
        guard case .unresolved = vm.phase else { Issue.record("Se esperaba .unresolved"); return }
        #expect(vm.canSubmit == false)
        await vm.create()
        #expect(await repo.createCalls == 1)
    }

    @Test("Errores de red durante la restauración nunca llevan al formulario", arguments: [IdentityError.offline, .timedOut, .temporarilyUnavailable, .cancelled])
    func networkErrorsNeverOfferCreation(_ error: IdentityError) async {
        let vm = IdentityViewModel(repository: StubIdentityRepository(restore: [.failure(error)]))
        await vm.start()
        guard case .unresolved = vm.phase else { Issue.record("Se esperaba .unresolved para \(error)"); return }
    }
}
