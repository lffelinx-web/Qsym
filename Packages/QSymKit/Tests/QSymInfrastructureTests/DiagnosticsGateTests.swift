@preconcurrency import FirebaseFirestore
import Foundation
import QSymCore
import Testing
@testable import QSymInfrastructure

@Suite("Diagnóstico: activación y clasificación (F0)")
struct DiagnosticsGateTests {
    private var release: [String: Any] { ["QSymBackend": "remote", "QSymBackendOverridable": "NO"] }

    @Test("Release normal: el diagnóstico está desactivado y el entorno no lo activa")
    func releaseOff() {
        var info = release; info["QSymDiagnostics"] = "NO"
        #expect(!DiagnosticsGate.isEnabled(infoDictionary: info, environment: ["QSYM_DIAGNOSTICS": "1"]))
    }

    @Test("Variante interna de diagnóstico: activado por la compilación")
    func diagnosticBuild() {
        var info = release; info["QSymDiagnostics"] = "YES"
        #expect(DiagnosticsGate.isEnabled(infoDictionary: info, environment: [:]))
    }

    @Test("Debug: solo con QSYM_DIAGNOSTICS=1")
    func debugOverride() {
        let debug: [String: Any] = ["QSymBackend": "local", "QSymBackendOverridable": "YES", "QSymDiagnostics": "NO"]
        #expect(!DiagnosticsGate.isEnabled(infoDictionary: debug, environment: [:]))
        #expect(DiagnosticsGate.isEnabled(infoDictionary: debug, environment: ["QSYM_DIAGNOSTICS": "1"]))
        #expect(!DiagnosticsGate.isEnabled(infoDictionary: debug, environment: ["QSYM_DIAGNOSTICS": "yes-please"]))
    }

    @Test("Clasificación del sondeo de Firestore")
    func classify() {
        func error(_ code: FirestoreErrorCode.Code) -> NSError { NSError(domain: FirestoreErrorDomain, code: code.rawValue) }
        #expect(FirebaseDiagnostics.classify(error(.permissionDenied)) == .deniedByRules)
        #expect(FirebaseDiagnostics.classify(error(.unauthenticated)) == .deniedByRules)
        #expect(FirebaseDiagnostics.classify(error(.notFound)) == .readAllowed)
        if case .unreachable = FirebaseDiagnostics.classify(error(.unavailable)) {} else { Issue.record("unavailable → sin respuesta") }
        if case .unreachable = FirebaseDiagnostics.classify(ProbeTimeout()) {} else { Issue.record("timeout → sin respuesta") }
    }
}
