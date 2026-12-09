import Foundation
import QSymCore
import QSymIdentity

/// Mensajería de UNA identidad: su outbox, su caché propia y su único motor de envío (§6.2 y §6.5).
/// La raíz de composición crea una sola por identidad; cada pantalla de conversación crea su
/// propio `ConversationSynchronizer` sobre la misma caché.
public final class MessagingSession: Sendable {
    public let me: QSymID
    public let repository: any MessageRepository
    public let outbox: any OutboxStore
    public let cache: any MessageCache
    public let engine: MessageSyncEngine
    /// Si no hay almacenamiento persistente, el motivo. La interfaz lo muestra siempre y no se envía
    /// nada (nunca se degrada a memoria en silencio).
    public let storageProblem: LocalStoreError?
    private let synchronizerConfiguration: ConversationSynchronizer.Configuration

    public init(
        me: QSymID,
        repository: any MessageRepository,
        outbox: any OutboxStore,
        cache: any MessageCache,
        isOnline: @escaping @Sendable () -> Bool = { true },
        engineConfiguration: MessageSyncEngine.Configuration = .init(),
        synchronizerConfiguration: ConversationSynchronizer.Configuration = .init(),
        storageProblem: LocalStoreError? = nil
    ) {
        self.me = me
        self.repository = repository
        self.outbox = outbox
        self.cache = cache
        self.storageProblem = storageProblem
        self.synchronizerConfiguration = synchronizerConfiguration
        self.engine = MessageSyncEngine(me: me, outbox: outbox, repository: repository, isOnline: isOnline, configuration: engineConfiguration)
    }

    /// Sesión en memoria (entorno local, vistas previas y pruebas).
    public static func inMemory(me: QSymID, repository: any MessageRepository) -> MessagingSession {
        MessagingSession(me: me, repository: repository, outbox: InMemoryOutboxStore(), cache: InMemoryMessageCache())
    }

    /// Sesión sin almacenamiento persistente: rechaza toda escritura con `reason`.
    public static func unavailable(me: QSymID, repository: any MessageRepository, reason: LocalStoreError) -> MessagingSession {
        MessagingSession(
            me: me, repository: repository,
            outbox: UnavailableOutboxStore(reason: reason), cache: UnavailableMessageCache(reason: reason),
            storageProblem: reason
        )
    }

    public func synchronizer(for conversation: ConversationID) -> ConversationSynchronizer {
        ConversationSynchronizer(conversation: conversation, repository: repository, cache: cache, outbox: outbox, configuration: synchronizerConfiguration)
    }

    /// Reanuda los envíos pendientes (al abrir la sesión, al volver a primer plano o con red).
    public func resume() {
        Task { await engine.flush() }
    }
}
