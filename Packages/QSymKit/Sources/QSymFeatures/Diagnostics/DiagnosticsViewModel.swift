import Foundation
import Observation
import QSymCore

/// ViewModel de la pantalla de diagnóstico (F0, solo compilaciones internas).
/// Traduce el estado técnico a textos claros. No guarda ni muestra tokens.
@MainActor
@Observable
public final class DiagnosticsViewModel {
    public struct Row: Equatable, Identifiable {
        public enum Tone: Equatable { case ok, warning, error, neutral }
        public let id: String
        public let title: String
        public let value: String
        public let detail: String?
        public let tone: Tone
    }

    public private(set) var snapshot: DiagnosticsSnapshot?
    public private(set) var isChecking = false
    public private(set) var isStartingSession = false
    public private(set) var sessionError: String?

    public let version: String
    private let diagnostics: any DiagnosticsProviding

    /// - Parameter version: «0.1.0 (12)», de `CFBundleShortVersionString` y `CFBundleVersion`.
    public init(diagnostics: any DiagnosticsProviding, version: String) {
        self.diagnostics = diagnostics
        self.version = version
    }

    public static func version(from info: [String: Any]?) -> String {
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    public func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        snapshot = await diagnostics.snapshot()
    }

    /// Crea una cuenta anónima de Firebase Authentication (no escribe en Firestore) y vuelve a comprobar.
    public func startAnonymousSession() async {
        guard !isStartingSession else { return }
        isStartingSession = true
        sessionError = nil
        defer { isStartingSession = false }
        do {
            try await diagnostics.startAnonymousSession()
        } catch {
            sessionError = "No se pudo crear la sesión anónima: \(error.localizedDescription)"
        }
        await refresh()
    }

    public var canStartSession: Bool {
        if case .absent? = snapshot?.session { return true }
        return false
    }

    public var rows: [Row] {
        guard let s = snapshot else { return [] }
        return [
            Row(id: "diagVersion", title: "Versión", value: version, detail: nil, tone: .neutral),
            Row(id: "diagBackend", title: "Servidor", value: s.backend, detail: nil, tone: .neutral),
            networkRow(s.network),
            sessionRow(s.session),
            firestoreRow(s.firestore),
        ]
    }

    public var sessionIdentifier: SessionIdentifier? {
        switch snapshot?.session {
        case .restored(let id), .createdThisLaunch(let id): id
        default: nil
        }
    }

    private func networkRow(_ n: DiagnosticsSnapshot.Network) -> Row {
        switch n {
        case .available: Row(id: "diagNetwork", title: "Red del dispositivo", value: "Disponible", detail: nil, tone: .ok)
        case .unavailable: Row(id: "diagNetwork", title: "Red del dispositivo", value: "Sin conexión", detail: "Modo avión o sin red", tone: .error)
        case .notApplicable: Row(id: "diagNetwork", title: "Red del dispositivo", value: "No aplica", detail: nil, tone: .neutral)
        }
    }

    private func sessionRow(_ session: DiagnosticsSnapshot.Session) -> Row {
        let title = "Sesión anónima (Firebase Auth)"
        switch session {
        case .absent:
            return Row(id: "diagAuth", title: title, value: "Sin sesión", detail: "No hay ninguna sesión guardada en este iPhone.", tone: .warning)
        case .restored:
            return Row(id: "diagAuth", title: title, value: "Restaurada del llavero",
                       detail: "La sesión ya existía al abrir la app.", tone: .ok)
        case .createdThisLaunch:
            return Row(id: "diagAuth", title: title, value: "Creada en este arranque",
                       detail: "Se creó una cuenta en Firebase Authentication. No se escribió nada en Firestore.", tone: .ok)
        case .failed(let reason):
            return Row(id: "diagAuth", title: title, value: "Error", detail: reason, tone: .error)
        case .notApplicable:
            return Row(id: "diagAuth", title: title, value: "No aplica", detail: nil, tone: .neutral)
        }
    }

    private func firestoreRow(_ f: DiagnosticsSnapshot.FirestoreAccess) -> Row {
        let title = "Acceso a Firestore"
        switch f {
        case .readAllowed:
            return Row(id: "diagFirestore", title: title, value: "Servidor accesible · lectura permitida", detail: nil, tone: .ok)
        case .deniedByRules:
            return Row(id: "diagFirestore", title: title, value: "Servidor accesible · denegado por reglas",
                       detail: "Esperado mientras el proyecto tenga denegación total.", tone: .ok)
        case .unreachable(let reason):
            return Row(id: "diagFirestore", title: title, value: "Sin respuesta del servidor", detail: reason, tone: .error)
        case .notApplicable:
            return Row(id: "diagFirestore", title: title, value: "No aplica", detail: nil, tone: .neutral)
        }
    }
}
