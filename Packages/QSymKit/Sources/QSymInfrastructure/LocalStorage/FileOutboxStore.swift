import Foundation
import QSymCore
import QSymIdentity
import QSymMessaging

/// Outbox persistente de una identidad (SPEC-001-C §6.1, §6.2 y §15 P5).
///
/// - **Un archivo JSON por mensaje** en `<identidad>/outbox/<MessageID>.json`, escrito de forma
///   atómica. Un archivo dañado afecta solo a ese mensaje.
/// - `enqueue` **escribe antes** de añadirlo en memoria: si la escritura falla (interrumpida o
///   sin espacio), lanza el error y el mensaje no existe.
/// - Los cambios de estado se aplican en memoria aunque falle la escritura (y se informa del
///   error): tras un relanzamiento, el estado guardado anterior solo provoca un reenvío
///   idempotente (`alreadyStored`), nunca una pérdida.
/// - Al cargar: un archivo ilegible se **aparta a cuarentena** y se informa; nunca se borra.
///   Los temporales `.tmp` de escrituras interrumpidas se descartan (nunca son la copia válida).
///   Un mensaje de otro remitente se informa y no se carga.
public actor FileOutboxStore: OutboxStore {
    public let me: QSymID
    private let identityDirectory: URL
    private let directory: URL
    private let io: any LocalFileIO

    private var loaded = false
    private var store: [MessageID: OutboxEntry] = [:]
    private var nextSequence: UInt64 = 1
    private var loadIssues: [LocalStoreIssue] = []
    /// Temporales descartados al cargar (escrituras interrumpidas).
    public private(set) var discardedTemporaries = 0

    public init(me: QSymID, identityDirectory: URL, io: any LocalFileIO = SystemFileIO()) {
        self.me = me
        self.identityDirectory = identityDirectory
        self.directory = identityDirectory.appendingPathComponent("outbox", isDirectory: true)
        self.io = io
    }

    private func url(for id: MessageID) -> URL { directory.appendingPathComponent("\(id.rawValue).json") }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let files = (try? io.contents(of: directory)) ?? []
        let decoder = JSONDecoder()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if file.pathExtension == "tmp" {
                try? io.remove(file)
                discardedTemporaries += 1
                continue
            }
            guard file.pathExtension == "json" else { continue }
            guard let data = try? io.read(file), let entry = try? decoder.decode(OutboxEntry.self, from: data),
                  file.deletingPathExtension().lastPathComponent == entry.id.rawValue
            else {
                let name = LocalMessagingStorage.quarantine(file, in: identityDirectory, io: io)
                loadIssues.append(LocalStoreIssue(kind: .quarantined, file: name))
                continue
            }
            guard entry.message.senderID == me else {
                loadIssues.append(LocalStoreIssue(kind: .foreignSender, file: file.lastPathComponent))
                continue
            }
            store[entry.id] = entry
            nextSequence = max(nextSequence, entry.sequence + 1)
        }
    }

    private func write(_ entry: OutboxEntry) throws(LocalStoreError) {
        do {
            try io.ensureDirectory(directory)
            try io.writeAtomically(try LocalMessagingStorage.encoder().encode(entry), to: url(for: entry.id))
        } catch {
            throw LocalMessagingStorage.classify(error)
        }
    }

    /// Aplica el cambio en memoria y lo guarda; si la escritura falla, informa del error.
    private func update(_ id: MessageID, _ change: (inout OutboxEntry) -> Void) throws(LocalStoreError) {
        loadIfNeeded()
        guard var entry = store[id] else { return }
        let before = entry
        change(&entry)
        guard entry != before else { return }
        store[id] = entry
        try write(entry)
    }

    // MARK: OutboxStore

    public func enqueue(_ message: OutgoingMessage) async throws(LocalStoreError) -> OutboxEntry {
        loadIfNeeded()
        if let existing = store[message.id] { return existing }
        let entry = OutboxEntry(message: message, sequence: nextSequence)
        try write(entry) // primero en disco…
        nextSequence += 1
        store[entry.id] = entry // …y solo entonces existe
        return entry
    }

    public func entries() async -> [OutboxEntry] {
        loadIfNeeded()
        return OutboxRules.ordered(store.values)
    }

    public func beginAttempt(_ id: MessageID) async throws(LocalStoreError) -> UInt64 {
        loadIfNeeded()
        var attempt: UInt64 = 0
        try update(id) { attempt = OutboxRules.beginAttempt(&$0) }
        return attempt
    }

    public func markSent(_ id: MessageID, receipt: StoreReceipt) async throws(LocalStoreError) {
        try update(id) { OutboxRules.markSent(&$0, receipt: receipt) }
    }

    public func recordRetryable(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) {
        try update(id) { OutboxRules.recordRetryable(&$0, error, attempt: attempt) }
    }

    public func markFailed(_ id: MessageID, _ error: MessagingError, attempt: UInt64) async throws(LocalStoreError) {
        try update(id) { OutboxRules.markFailed(&$0, error, attempt: attempt) }
    }

    public func retry(_ id: MessageID, newID: MessageID?) async throws(LocalStoreError) {
        loadIfNeeded()
        guard let entry = store[id], let replacement = OutboxRules.retry(entry, newID: newID) else { return }
        try write(replacement)
        store[replacement.id] = replacement
        if replacement.id != id {
            store[id] = nil
            try? io.remove(url(for: id))
        }
    }

    public func removeConfirmed(_ ids: Set<MessageID>) async throws(LocalStoreError) {
        loadIfNeeded()
        for id in ids where store[id]?.state.isSent == true {
            store[id] = nil
            try? io.remove(url(for: id))
        }
    }

    public func issues() async -> [LocalStoreIssue] {
        loadIfNeeded()
        return loadIssues
    }
}
