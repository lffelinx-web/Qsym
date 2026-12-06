@preconcurrency import FirebaseFirestore
import Foundation
import QSymCore

/// Comprueba de verdad que el servidor de Firestore responde.
///
/// Lee un documento de sondeo directamente del servidor (`source: .server`). Cualquier
/// respuesta del servidor, incluido «permiso denegado» por las reglas de denegación por
/// defecto, demuestra que es alcanzable. Los errores de red o el tiempo agotado se
/// informan como `unreachable`. Nunca se devuelve `reachable` sin respuesta real.
public final class FirestoreConnectivityProbe: ConnectivityChecking, @unchecked Sendable {
    static let probeCollection = "_qsym_probe"
    static let probeDocument = "ping"

    private let firestore: Firestore
    private let timeout: Duration

    public init(services: FirebaseServices, timeout: Duration = .seconds(8)) {
        self.firestore = services.firestore
        self.timeout = timeout
    }

    public func check() async -> ConnectivityStatus {
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await self.readProbe() }
                group.addTask {
                    try await Task.sleep(for: self.timeout)
                    throw ProbeTimeout()
                }
                defer { group.cancelAll() }
                try await group.next()
            }
            return .reachable
        } catch {
            return Self.classify(error)
        }
    }

    private func readProbe() async throws {
        _ = try await firestore
            .collection(Self.probeCollection)
            .document(Self.probeDocument)
            .getDocument(source: .server)
    }

    /// Traduce un error de lectura en estado de conectividad.
    static func classify(_ error: any Error) -> ConnectivityStatus {
        if error is ProbeTimeout {
            return .unreachable(reason: "Tiempo de espera agotado")
        }
        let nsError = error as NSError
        guard nsError.domain == FirestoreErrorDomain,
              let code = FirestoreErrorCode.Code(rawValue: nsError.code)
        else {
            return .unreachable(reason: nsError.localizedDescription)
        }
        switch code {
        case .permissionDenied, .notFound, .unauthenticated:
            // El servidor evaluó la solicitud: hay conectividad.
            return .reachable
        default:
            return .unreachable(reason: "Firestore: \(nsError.localizedDescription)")
        }
    }
}

struct ProbeTimeout: Error {}
