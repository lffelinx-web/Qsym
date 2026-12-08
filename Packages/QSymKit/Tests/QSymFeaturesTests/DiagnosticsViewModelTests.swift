import Foundation
import QSymCore
import Testing
@testable import QSymFeatures

actor FakeDiagnostics: DiagnosticsProviding {
    var session: DiagnosticsSnapshot.Session = .absent
    var firestore: DiagnosticsSnapshot.FirestoreAccess = .deniedByRules
    var network: DiagnosticsSnapshot.Network = .available
    var failStart = false
    private(set) var starts = 0

    func configure(session: DiagnosticsSnapshot.Session? = nil, firestore: DiagnosticsSnapshot.FirestoreAccess? = nil,
                   network: DiagnosticsSnapshot.Network? = nil, failStart: Bool? = nil) {
        if let session { self.session = session }
        if let firestore { self.firestore = firestore }
        if let network { self.network = network }
        if let failStart { self.failStart = failStart }
    }

    func snapshot() async -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(backend: "Firebase (lfaz-qsym-dev)", network: network, session: session, firestore: firestore, checkedAt: Date())
    }

    func startAnonymousSession() async throws {
        starts += 1
        if failStart { throw URLError(.notConnectedToInternet) }
        session = .createdThisLaunch(SessionIdentifier(uid: "uid-creado-0000000000"))
    }
}

@MainActor
@Suite("DiagnosticsViewModel (F0)")
struct DiagnosticsViewModelTests {
    private func value(_ model: DiagnosticsViewModel, _ id: String) -> String? {
        model.rows.first { $0.id == id }?.value
    }

    @Test("Sin sesión: ofrece crearla; Firestore denegado por reglas = servidor accesible")
    func noSession() async {
        let fake = FakeDiagnostics()
        let model = DiagnosticsViewModel(diagnostics: fake, version: "0.1.0 (7)")
        await model.refresh()
        #expect(value(model, "diagVersion") == "0.1.0 (7)")
        #expect(value(model, "diagAuth") == "Sin sesión")
        #expect(value(model, "diagFirestore") == "Servidor accesible · denegado por reglas")
        #expect(value(model, "diagNetwork") == "Disponible")
        #expect(model.canStartSession)
        #expect(model.sessionIdentifier == nil)
    }

    @Test("Crear sesión: Auth, no Firestore; se muestra parcialmente y no se ofrece otra")
    func createSession() async {
        let fake = FakeDiagnostics()
        let model = DiagnosticsViewModel(diagnostics: fake, version: "0.1.0 (7)")
        await model.refresh()
        await model.startAnonymousSession()
        #expect(value(model, "diagAuth") == "Creada en este arranque")
        #expect(model.rows.first { $0.id == "diagAuth" }?.detail?.contains("No se escribió nada en Firestore") == true)
        #expect(model.sessionIdentifier?.masked == "uid…00")
        #expect(!model.canStartSession)
        #expect(await fake.starts == 1)
    }

    @Test("Error al crear la sesión: mensaje visible y sin sesión")
    func createFails() async {
        let fake = FakeDiagnostics()
        await fake.configure(failStart: true)
        let model = DiagnosticsViewModel(diagnostics: fake, version: "0.1.0 (7)")
        await model.startAnonymousSession()
        #expect(model.sessionError?.contains("No se pudo crear la sesión anónima") == true)
        #expect(model.canStartSession)
    }

    @Test("Sin red y sin servidor: estados de error; la sesión restaurada se conserva")
    func offline() async {
        let fake = FakeDiagnostics()
        await fake.configure(session: .restored(SessionIdentifier(uid: "uid-restaurado-000000")),
                             firestore: .unreachable(reason: "Tiempo de espera agotado"), network: .unavailable)
        let model = DiagnosticsViewModel(diagnostics: fake, version: "0.1.0 (7)")
        await model.refresh()
        #expect(value(model, "diagNetwork") == "Sin conexión")
        #expect(value(model, "diagFirestore") == "Sin respuesta del servidor")
        #expect(value(model, "diagAuth") == "Restaurada del llavero")
        #expect(!model.canStartSession)
    }

    @Test("Versión desde el Info.plist")
    func version() {
        #expect(DiagnosticsViewModel.version(from: ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "12"]) == "0.1.0 (12)")
        #expect(DiagnosticsViewModel.version(from: nil) == "? (?)")
    }
}
