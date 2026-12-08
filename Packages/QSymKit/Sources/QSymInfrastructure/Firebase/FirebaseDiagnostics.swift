@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseFirestore
import Foundation
import os
import QSymCore

/// Diagnóstico real contra Firebase (fase F0).
///
/// - Sesión: lee `Auth.currentUser` (persistida en el llavero). Registra si ya existía al
///   arrancar o si se creó en este arranque. Nunca lee ni muestra tokens.
/// - Firestore: lee el documento de sondeo `_qsym_probe/ping` **del servidor**. No escribe nada.
/// - Red: `NWPathMonitor`, para distinguir «sin red» de «servidor inaccesible».
public final class FirebaseDiagnostics: DiagnosticsProviding, @unchecked Sendable {
    private let auth: Auth
    private let firestore: Firestore
    private let path: any NetworkPathStatusProviding
    private let backend: String
    private let timeout: Duration
    /// UID creado en este proceso con `startAnonymousSession()`.
    private let createdUID = OSAllocatedUnfairLock<String?>(initialState: nil)

    public init(services: FirebaseServices, backend: String, path: any NetworkPathStatusProviding = NetworkPathStatus.shared,
                timeout: Duration = .seconds(10)) {
        self.auth = services.auth
        self.firestore = services.firestore
        self.path = path
        self.backend = backend
        self.timeout = timeout
    }

    public func snapshot() async -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(
            backend: backend,
            network: path.isSatisfied ? .available : .unavailable,
            session: session(),
            firestore: await firestoreAccess(),
            checkedAt: Date()
        )
    }

    public func startAnonymousSession() async throws {
        guard auth.currentUser == nil else { return }
        let result = try await auth.signInAnonymously()
        createdUID.withLock { $0 = result.user.uid }
    }

    private func session() -> DiagnosticsSnapshot.Session {
        guard let uid = auth.currentUser?.uid else { return .absent }
        let id = SessionIdentifier(uid: uid)
        return createdUID.withLock { $0 } == uid ? .createdThisLaunch(id) : .restored(id)
    }

    private func firestoreAccess() async -> DiagnosticsSnapshot.FirestoreAccess {
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    _ = try await self.firestore
                        .collection(FirestoreConnectivityProbe.probeCollection)
                        .document(FirestoreConnectivityProbe.probeDocument)
                        .getDocument(source: .server)
                }
                group.addTask {
                    try await Task.sleep(for: self.timeout)
                    throw ProbeTimeout()
                }
                defer { group.cancelAll() }
                try await group.next()
            }
            return .readAllowed
        } catch {
            return Self.classify(error)
        }
    }

    static func classify(_ error: any Error) -> DiagnosticsSnapshot.FirestoreAccess {
        if error is ProbeTimeout { return .unreachable(reason: "Tiempo de espera agotado") }
        let nsError = error as NSError
        guard nsError.domain == FirestoreErrorDomain, let code = FirestoreErrorCode.Code(rawValue: nsError.code) else {
            return .unreachable(reason: nsError.localizedDescription)
        }
        switch code {
        case .permissionDenied, .unauthenticated: return .deniedByRules
        case .notFound: return .readAllowed
        default: return .unreachable(reason: "Firestore: \(nsError.localizedDescription)")
        }
    }
}

/// Diagnóstico del entorno local (sin red ni Firebase).
public struct LocalDiagnostics: DiagnosticsProviding {
    public init() {}
    public func snapshot() async -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(backend: "Local (en memoria)", network: .notApplicable, session: .notApplicable,
                            firestore: .notApplicable, checkedAt: Date())
    }
    public func startAnonymousSession() async throws {}
}

/// Interruptor de la pantalla de diagnóstico, fijado en la compilación.
///
/// `QSymDiagnostics` (Info.plist) ← ajuste `QSYM_DIAGNOSTICS`: `NO` en Debug y Release; el
/// workflow de distribución lo pone a `YES` solo en la variante interna de diagnóstico.
/// En compilaciones con anulación permitida (Debug), `QSYM_DIAGNOSTICS=1` lo activa para pruebas.
public enum DiagnosticsGate {
    public static let infoKey = "QSymDiagnostics"

    public static func isEnabled(infoDictionary info: [String: Any]?, environment: [String: String]) -> Bool {
        let value = (info?[infoKey] as? String)?.lowercased() ?? ""
        if ["yes", "true", "1"].contains(value) { return true }
        let policy = BuildBackendPolicy(infoDictionary: info)
        return policy.allowsEnvironmentOverride && environment["QSYM_DIAGNOSTICS"] == "1"
    }
}
