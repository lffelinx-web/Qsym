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
            dict[me] = session
            return (session, true)
        }
        if created { session.resume() }
        return session
    }

    /// Reanuda todas (vuelta a primer plano).
    public func resumeAll() {
        for session in sessions.withLock({ Array($0.values) }) { session.resume() }
    }

    /// Archivos en `Application Support/QSym/<QSymID>/`; si la carpeta no se puede crear, en memoria
    /// (y la interfaz lo indica por la falta de persistencia; nunca se envía sin outbox).
    public static func onDisk(repository: any MessageRepository, network: any NetworkPathStatusProviding = NetworkPathStatus.shared) -> MessagingSessions {
        MessagingSessions { me in
            let isOnline: @Sendable () -> Bool = { network.isSatisfied }
            guard let directory = try? LocalMessagingStorage.directory(for: me) else {
                return MessagingSession(me: me, repository: repository, outbox: InMemoryOutboxStore(), cache: InMemoryMessageCache(), isOnline: isOnline)
            }
            return MessagingSession(
                me: me, repository: repository,
                outbox: FileOutboxStore(me: me, identityDirectory: directory),
                cache: FileMessageCache(identityDirectory: directory),
                isOnline: isOnline
            )
        }
    }

    public static func inMemory(repository: any MessageRepository) -> MessagingSessions {
        MessagingSessions { me in MessagingSession.inMemory(me: me, repository: repository) }
    }
}
