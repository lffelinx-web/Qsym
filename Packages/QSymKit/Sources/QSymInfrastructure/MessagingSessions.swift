import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging
import Synchronization

/// Una sola `MessagingSession` por identidad durante la vida del proceso (un único motor de envío).
/// La primera vez que se pide, reanuda los pendientes guardados (recuperación tras relanzar).
public final class MessagingSessions: Sendable {
    private let sessions = Mutex<[QSymID: MessagingSession]>([:])
    private let make: @Sendable (QSymID) -> MessagingSession

    public init(make: @escaping @Sendable (QSymID) -> MessagingSession) {
        self.make = make
    }

    public func session(for me: QSymID) -> MessagingSession {
        let (session, created) = sessions.withLock { dict -> (MessagingSession, Bool) in
            if let existing = dict[me] { return (existing, false) }
            let session = make(me)
            // Sin almacenamiento no se guarda: la próxima vez se vuelve a intentar crear la carpeta.
            if session.storageProblem == nil { dict[me] = session }
            return (session, true)
        }
        if created, session.storageProblem == nil { session.resume() }
        return session
    }

    /// Reanuda todas (vuelta a primer plano).
    public func resumeAll() {
        for session in sessions.withLock({ Array($0.values) }) { session.resume() }
    }

    /// Archivos en `Application Support/QSym/<QSymID>/`. Si la carpeta no se puede crear, **no se
    /// degrada a memoria**: la sesión rechaza toda escritura (`storageUnavailable` o
    /// `insufficientStorage`), no se envía nada y la interfaz lo muestra. `root` e `io` son para las pruebas.
    public static func onDisk(
        repository: any MessageRepository,
        network: any NetworkPathStatusProviding = NetworkPathStatus.shared,
        root: URL? = nil,
        io: any LocalFileIO = SystemFileIO()
    ) -> MessagingSessions {
        MessagingSessions { me in
            let isOnline: @Sendable () -> Bool = { network.isSatisfied }
            let directory: URL
            do {
                directory = try LocalMessagingStorage.directory(for: me, root: root, io: io)
            } catch {
                let reason = LocalMessagingStorage.classify(error)
                return .unavailable(me: me, repository: repository, reason: reason == .insufficientStorage ? .insufficientStorage : .storageUnavailable)
            }
            return MessagingSession(
                me: me, repository: repository,
                outbox: FileOutboxStore(me: me, identityDirectory: directory, io: io),
                cache: FileMessageCache(identityDirectory: directory, io: io),
                isOnline: isOnline
            )
        }
    }

    public static func inMemory(repository: any MessageRepository) -> MessagingSessions {
        MessagingSessions { me in MessagingSession.inMemory(me: me, repository: repository) }
    }
}
