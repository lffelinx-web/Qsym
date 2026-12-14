import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Historial confirmado y cursor de continuidad de una identidad (SPEC-001-C §6.3, §15 P3 y P5).
///
/// - Un archivo por conversación en `<identidad>/cache/<cid>.json`, escrito de forma atómica.
/// - **La memoria solo cambia si la escritura tuvo éxito:** el cursor nunca avanza sin estar
///   guardado, y nunca antes que los mensajes que cubre.
/// - Un archivo ilegible se aparta a cuarentena y la conversación empieza vacía (sin cursor):
///   la siguiente puesta al día la reconstruye desde el servidor.
public actor FileMessageCache: MessageCache {
    struct Stored: Codable, Equatable {
        var version = 1
        var messages: [ServerMessage] = []
        var syncedThrough: MessageCursor?
        var hasOlder = false
    }

    private let identityDirectory: URL
    private let directory: URL
    private let io: any LocalFileIO
    private var conversations: [ConversationID: Stored] = [:]
    private var loadIssues: [LocalStoreIssue] = []

    public init(identityDirectory: URL, io: any LocalFileIO = SystemFileIO()) {
        self.identityDirectory = identityDirectory
        self.directory = identityDirectory.appendingPathComponent("cache", isDirectory: true)
        self.io = io
    }

    private func url(for id: ConversationID) -> URL { directory.appendingPathComponent("\(id.rawValue).json") }

    private func load(_ id: ConversationID) -> Stored? {
        if let cached = conversations[id] { return cached }
        let file = url(for: id)
        guard io.fileExists(file) else { return nil }
        guard let data = try? io.read(file), let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            let name = LocalMessagingStorage.quarantine(file, in: identityDirectory, io: io)
            loadIssues.append(LocalStoreIssue(kind: .quarantined, file: name))
            return nil
        }
        conversations[id] = stored
        return stored
    }

    /// Escribe y, solo si se guardó, actualiza la memoria.
    private func save(_ id: ConversationID, _ change: (inout Stored) -> Void) throws(LocalStoreError) {
        var stored = load(id) ?? Stored()
        let before = conversations[id]
        change(&stored)
        if let before, before == stored { return }
        do {
            try io.ensureDirectory(directory)
            try io.writeAtomically(try LocalMessagingStorage.encoder().encode(stored), to: url(for: id))
        } catch {
            throw LocalMessagingStorage.classify(error)
        }
        conversations[id] = stored
    }

    // MARK: MessageCache

    public func timeline(_ id: ConversationID, limit: Int) async -> [ServerMessage] {
        Array((load(id)?.messages ?? []).suffix(limit))
    }

    public func messages(_ id: ConversationID, before: MessageCursor, limit: Int) async -> [ServerMessage] {
        Array((load(id)?.messages ?? []).filter { $0.cursor < before }.suffix(limit))
    }

    public func all(_ id: ConversationID) async -> [ServerMessage] { load(id)?.messages ?? [] }

    public func merge(_ messages: [ServerMessage], in id: ConversationID) async throws(LocalStoreError) {
        try save(id) { $0.messages = CacheRules.merged($0.messages, with: messages.filter { $0.conversationID == id }) }
    }

    public func syncedThrough(_ id: ConversationID) async -> MessageCursor? { load(id)?.syncedThrough }

    public func setSyncedThrough(_ cursor: MessageCursor, in id: ConversationID) async throws(LocalStoreError) {
        try save(id) { $0.syncedThrough = cursor }
    }

    public func hasOlderOnServer(_ id: ConversationID) async -> Bool { load(id)?.hasOlder ?? false }

    public func setHasOlderOnServer(_ value: Bool, in id: ConversationID) async throws(LocalStoreError) {
        try save(id) { $0.hasOlder = value }
    }

    public func knows(_ id: ConversationID) async -> Bool { load(id) != nil }

    public func issues() async -> [LocalStoreIssue] { loadIssues }

    /// Olvida lo cargado en memoria (para simular un relanzamiento en las pruebas).
    func dropMemory() { conversations = [:] }
}
