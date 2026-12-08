import FirebaseFirestore
import Foundation
import Testing
@testable import QSymInfrastructure

@Suite("FirestoreConnectivityProbe.classify")
struct ConnectivityProbeTests {
    private func firestoreError(_ code: FirestoreErrorCode.Code) -> NSError {
        NSError(domain: FirestoreErrorDomain, code: code.rawValue, userInfo: [NSLocalizedDescriptionKey: "x"])
    }

    @Test("Respuestas del servidor implican conectividad",
          arguments: [FirestoreErrorCode.Code.permissionDenied, .notFound, .unauthenticated])
    func serverAnswered(_ code: FirestoreErrorCode.Code) {
        #expect(FirestoreConnectivityProbe.classify(firestoreError(code)) == .reachable)
    }

    @Test("Errores de red implican falta de conectividad",
          arguments: [FirestoreErrorCode.Code.unavailable, .deadlineExceeded, .internal])
    func networkFailure(_ code: FirestoreErrorCode.Code) {
        guard case .unreachable = FirestoreConnectivityProbe.classify(firestoreError(code)) else {
            Issue.record("Se esperaba unreachable para \(code)")
            return
        }
    }

    @Test("El tiempo agotado y los errores ajenos no son conectividad")
    func timeoutAndForeign() {
        #expect(FirestoreConnectivityProbe.classify(ProbeTimeout()) == .unreachable(reason: "Tiempo de espera agotado"))
        guard case .unreachable = FirestoreConnectivityProbe.classify(URLError(.notConnectedToInternet)) else {
            Issue.record("Un URLError no debe considerarse conectividad")
            return
        }
    }
}
