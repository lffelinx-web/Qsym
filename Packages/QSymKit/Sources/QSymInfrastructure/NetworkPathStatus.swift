import Network
import os

/// Estado de la ruta de red del dispositivo (NWPathMonitor). Permite distinguir
/// «sin conexión» (no hay ruta) de «servidor no disponible» (hay ruta, pero el servicio falla).
public protocol NetworkPathStatusProviding: Sendable {
    var isSatisfied: Bool { get }
}

public final class NetworkPathStatus: NetworkPathStatusProviding, @unchecked Sendable {
    public static let shared = NetworkPathStatus()

    private let monitor = NWPathMonitor()
    private let satisfied = OSAllocatedUnfairLock(initialState: true)

    private init() {
        monitor.pathUpdateHandler = { [satisfied] path in
            satisfied.withLock { $0 = path.status == .satisfied }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    public var isSatisfied: Bool { satisfied.withLock { $0 } }
}

/// Valor fijo, para pruebas.
public struct FixedNetworkPathStatus: NetworkPathStatusProviding {
    public let isSatisfied: Bool
    public init(isSatisfied: Bool) { self.isSatisfied = isSatisfied }
}
