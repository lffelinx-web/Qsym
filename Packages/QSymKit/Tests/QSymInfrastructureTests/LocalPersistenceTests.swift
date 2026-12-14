import Foundation
import Synchronization
import Testing
import QSymCore
import QSymIdentity
@testable import QSymMessaging
@testable import QSymInfrastructure

let alicePersist = QSymID("AAAAAAAAAAAAAAAA")!
let bobPersist = QSymID("BBBBBBBBBBBBBBBB")!
let cidPersist = ConversationID("dm1_AAAAAAAAAAAAAAAA_BBBBBBBBBBBBBBBB")

/// Carpeta temporal propia de cada prueba.
func temporaryRoot() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("qsym-c3-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func outgoingPersist(_ text: String, from sender: QSymID = alicePersist, at seconds: Double = 0) -> OutgoingMessage {
    OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cidPersist, senderID: sender, body: try! MessageBody(text), clientCreatedAt: Date(timeIntervalSince1970: seconds))
}

func serverPersist(_ text: String, second: Int64, nanos: Int32 = 0, from sender: QSymID = bobPersist) -> ServerMessage {
    ServerMessage(id: ULIDGenerator.shared.next(), conversationID: cidPersist, senderID: sender, body: text, serverCreatedAt: ServerTimestamp(seconds: second, nanos: nanos))
}

/// Sistema de archivos con fallos inyectables: escritura interrumpida (deja un temporal a medias
/// y no renombra) o sin espacio.
final class FaultyFileIO: LocalFileIO {
    enum Fault: Sendable { case interrupted, diskFull }
    private let base = SystemFileIO()
    private let faults = Mutex<[Fault]>([])
    private let persistent = Mutex<Fault?>(nil)

    /// Las próximas escrituras fallan, una por elemento.
    func failNext(_ fault: Fault, times: Int = 1) { faults.withLock { $0 += Array(repeating: fault, count: times) } }
    /// Todas las escrituras fallan hasta `nil`.
    func failAlways(_ fault: Fault?) { persistent.withLock { $0 = fault } }

    func read(_ url: URL) throws -> Data { try base.read(url) }

    func writeAtomically(_ data: Data, to url: URL) throws {
        let fault = persistent.withLock { $0 } ?? faults.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        switch fault {
        case .interrupted?:
            // Se queda a medias: un temporal truncado y sin renombrar.
            try data.prefix(data.count / 2).write(to: url.appendingPathExtension("tmp"))
            throw POSIXError(.EIO)
        case .diskFull?:
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        case nil:
            try base.writeAtomically(data, to: url)
        }
    }

    func contents(of directory: URL) throws -> [URL] { try base.contents(of: directory) }
    func move(_ source: URL, to destination: URL) throws { try base.move(source, to: destination) }
    func remove(_ url: URL) throws { try base.remove(url) }
    func fileExists(_ url: URL) -> Bool { base.fileExists(url) }
    private let directoryFault = Mutex<Fault?>(nil)
    /// Crear carpetas falla hasta `nil` (Application Support no disponible o sin espacio).
    func failDirectories(_ fault: Fault?) { directoryFault.withLock { $0 = fault } }
    func ensureDirectory(_ url: URL) throws {
        switch directoryFault.withLock({ $0 }) {
        case .diskFull?: throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        case .interrupted?: throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        case nil: try base.ensureDirectory(url)
        }
    }
}

@Suite("C3 · FileOutboxStore (persistencia atómica)")
struct FileOutboxStoreTests {
    @Test("Persiste y se recupera tras «relanzar» (otra instancia sobre la misma carpeta)")
    func survivesRelaunch() async throws {
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        let first = FileOutboxStore(me: alicePersist, identityDirectory: dir)
        let a = try await first.enqueue(outgoingPersist("uno")), b = try await first.enqueue(outgoingPersist("dos"))
        _ = try await first.enqueue(outgoingPersist("tres"))
        let attempt = try await first.beginAttempt(a.id)
        try await first.markSent(a.id, receipt: StoreReceipt(outcome: .stored, serverCreatedAt: ServerTimestamp(seconds: 5, nanos: 0)))
        try await first.recordRetryable(b.id, .offline, attempt: 0)

        let relaunched = FileOutboxStore(me: alicePersist, identityDirectory: dir)
        let reloaded = await relaunched.entries()
        let original = await first.entries()
        #expect(reloaded == original)
        #expect(reloaded.map(\.message.body.text) == ["uno", "dos", "tres"], "FIFO por orden de llegada")
        #expect(reloaded[0].state.isSent && reloaded[0].attemptID == attempt)
        #expect(reloaded[1].isPending && reloaded[2].isPending)
        // Una cuarta entrada continúa la secuencia.
        let fourth = try await relaunched.enqueue(outgoingPersist("cuatro"))
        #expect(fourth.sequence == reloaded[2].sequence + 1)
    }

    @Test("Escritura interrumpida al encolar: error, el mensaje no existe y los demás siguen intactos")
    func interruptedEnqueue() async throws {
        let io = FaultyFileIO()
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot(), io: io)
        let store = FileOutboxStore(me: alicePersist, identityDirectory: dir, io: io)
        _ = try await store.enqueue(outgoingPersist("guardado"))
        io.failNext(.interrupted)
        await #expect(throws: LocalStoreError.writeFailed) { try await store.enqueue(outgoingPersist("interrumpido")) }
        #expect(await store.entries().map(\.message.body.text) == ["guardado"])

        let relaunched = FileOutboxStore(me: alicePersist, identityDirectory: dir, io: io)
        #expect(await relaunched.entries().map(\.message.body.text) == ["guardado"])
        #expect(await relaunched.discardedTemporaries == 1, "El temporal a medias se descarta: nunca fue la copia válida")
        #expect(await relaunched.issues().isEmpty)
    }

    @Test("Sin espacio: insufficientStorage y nada se añade")
    func diskFull() async throws {
        let io = FaultyFileIO()
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot(), io: io)
        let store = FileOutboxStore(me: alicePersist, identityDirectory: dir, io: io)
        io.failNext(.diskFull)
        await #expect(throws: LocalStoreError.insufficientStorage) { try await store.enqueue(outgoingPersist("sin sitio")) }
        #expect(await store.entries().isEmpty)
        let ok = try await store.enqueue(outgoingPersist("con sitio"))
        #expect(await store.entries().map(\.id) == [ok.id])
    }

    @Test("Un cambio de estado que no se puede guardar se aplica en memoria y se informa; al relanzar solo se reenvía")
    func stateUpdateFailure() async throws {
        let io = FaultyFileIO()
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot(), io: io)
        let store = FileOutboxStore(me: alicePersist, identityDirectory: dir, io: io)
        let entry = try await store.enqueue(outgoingPersist("hola"))
        io.failNext(.diskFull)
        await #expect(throws: LocalStoreError.insufficientStorage) {
            try await store.markSent(entry.id, receipt: StoreReceipt(outcome: .stored, serverCreatedAt: ServerTimestamp(seconds: 1, nanos: 0)))
        }
        #expect(await store.entries().first?.state.isSent == true, "En esta sesión ya consta como enviado")
        let relaunched = FileOutboxStore(me: alicePersist, identityDirectory: dir, io: io)
        #expect(await relaunched.entries().first?.isPending == true, "Tras relanzar sigue pendiente: el reenvío será alreadyStored, nunca una pérdida")
    }

    @Test("Archivo dañado: se aparta a cuarentena (no se borra), se informa y los demás se cargan")
    func corruptedFile() async throws {
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        let store = FileOutboxStore(me: alicePersist, identityDirectory: dir)
        let entries = [try await store.enqueue(outgoingPersist("uno")), try await store.enqueue(outgoingPersist("dos")), try await store.enqueue(outgoingPersist("tres"))]
        let damaged = dir.appendingPathComponent("outbox/\(entries[1].id.rawValue).json")
        try Data("{\"message\": tru".utf8).write(to: damaged)

        let relaunched = FileOutboxStore(me: alicePersist, identityDirectory: dir)
        #expect(await relaunched.entries().map(\.message.body.text) == ["uno", "tres"])
        let issues = await relaunched.issues()
        #expect(issues.count == 1 && issues.first?.kind == .quarantined)
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("quarantine").path)
        #expect(quarantined.count == 1, "El archivo dañado se conserva aparte")
        #expect(!FileManager.default.fileExists(atPath: damaged.path))
    }

    @Test("Un mensaje de otra identidad en el outbox se ignora y se informa (§6.5)")
    func foreignSender() async throws {
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        let foreign = FileOutboxStore(me: bobPersist, identityDirectory: dir)
        _ = try await foreign.enqueue(outgoingPersist("de Bob", from: bobPersist))
        let mine = FileOutboxStore(me: alicePersist, identityDirectory: dir)
        #expect(await mine.entries().isEmpty)
        #expect(await mine.issues().map(\.kind) == [.foreignSender])
    }

    @Test("Espacios por identidad separados y excluidos de la copia de seguridad (§15 P5)")
    func identityIsolation() async throws {
        let root = temporaryRoot()
        let dirA = try LocalMessagingStorage.directory(for: alicePersist, root: root)
        let dirB = try LocalMessagingStorage.directory(for: bobPersist, root: root)
        #expect(dirA != dirB && dirA.lastPathComponent == alicePersist.rawValue)
        _ = try await FileOutboxStore(me: alicePersist, identityDirectory: dirA).enqueue(outgoingPersist("de A"))
        try await FileMessageCache(identityDirectory: dirA).merge([serverPersist("historial de A", second: 1)], in: cidPersist)
        #expect(await FileOutboxStore(me: bobPersist, identityDirectory: dirB).entries().isEmpty)
        let cacheB = FileMessageCache(identityDirectory: dirB)
        let bSees = await cacheB.all(cidPersist), bKnows = await cacheB.knows(cidPersist)
        #expect(bSees.isEmpty && !bKnows)
        let excluded = try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
    }
}

@Suite("C3 · FileMessageCache (cursor solo con datos guardados)")
struct FileMessageCacheTests {
    @Test("Mensajes y cursor sobreviven al relanzamiento; NFC y NFD byte a byte")
    func survivesRelaunch() async throws {
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        let cache = FileMessageCache(identityDirectory: dir)
        let messages = [serverPersist("Caf\u{E9}", second: 1), serverPersist("Cafe\u{301}", second: 2), serverPersist("👨‍👩‍👧‍👦 \u{2067}مرحبا\u{2069}", second: 3)]
        try await cache.merge(messages, in: cidPersist)
        try await cache.setSyncedThrough(messages[2].cursor, in: cidPersist)

        let relaunched = FileMessageCache(identityDirectory: dir)
        let reloaded = await relaunched.all(cidPersist)
        #expect(reloaded.map(\.id) == messages.map(\.id))
        let bytesPreserved = zip(reloaded, messages).allSatisfy { Array($0.body.utf8) == Array($1.body.utf8) }
        #expect(bytesPreserved)
        #expect(await relaunched.syncedThrough(cidPersist) == messages[2].cursor)
        #expect(await relaunched.knows(cidPersist))
    }

    @Test("Si el cursor no se puede guardar, no avanza (ni en memoria ni en disco)")
    func cursorNotAdvancedWithoutPersistence() async throws {
        let io = FaultyFileIO()
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot(), io: io)
        let cache = FileMessageCache(identityDirectory: dir, io: io)
        let first = serverPersist("uno", second: 1), second = serverPersist("dos", second: 2)
        try await cache.merge([first, second], in: cidPersist)
        try await cache.setSyncedThrough(first.cursor, in: cidPersist)
        io.failNext(.interrupted)
        await #expect(throws: LocalStoreError.writeFailed) { try await cache.setSyncedThrough(second.cursor, in: cidPersist) }
        #expect(await cache.syncedThrough(cidPersist) == first.cursor)
        #expect(await FileMessageCache(identityDirectory: dir, io: io).syncedThrough(cidPersist) == first.cursor)
        io.failNext(.diskFull)
        await #expect(throws: LocalStoreError.insufficientStorage) { try await cache.merge([serverPersist("tres", second: 3)], in: cidPersist) }
        #expect(await cache.all(cidPersist).count == 2, "Lo no guardado no aparece")
    }

    @Test("Caché dañada: cuarentena y la conversación empieza vacía, sin cursor (se reconstruye del servidor)")
    func corrupted() async throws {
        let dir = try LocalMessagingStorage.directory(for: alicePersist, root: temporaryRoot())
        let cache = FileMessageCache(identityDirectory: dir)
        try await cache.merge([serverPersist("uno", second: 1)], in: cidPersist)
        try Data("no es json".utf8).write(to: dir.appendingPathComponent("cache/\(cidPersist.rawValue).json"))
        let relaunched = FileMessageCache(identityDirectory: dir)
        #expect(await relaunched.all(cidPersist).isEmpty)
        #expect(await relaunched.syncedThrough(cidPersist) == nil)
        #expect(await relaunched.issues().map(\.kind) == [.quarantined])
    }
}

/// Red siempre disponible para las sesiones de prueba.
private struct AlwaysOnline: NetworkPathStatusProviding {
    var isSatisfied: Bool { true }
}

@Suite("C3 · Observación 1: sin carpeta de mensajes nunca se degrada a memoria")
struct UnavailableStorageTests {
    @Test("La carpeta no se puede crear → la sesión rechaza todo, no envía nada y al recuperarse persiste en disco")
    func noSilentInMemoryFallback() async throws {
        let io = FaultyFileIO(), root = temporaryRoot(), repo = ScriptedMessageRepository()
        io.failDirectories(.interrupted)
        let sessions = MessagingSessions.onDisk(repository: repo, network: AlwaysOnline(), root: root, io: io)

        let broken = sessions.session(for: alicePersist)
        #expect(broken.storageProblem == .storageUnavailable)
        await #expect(throws: LocalStoreError.storageUnavailable) { try await broken.engine.send(outgoingPersist("no se puede guardar")) }
        #expect(await broken.outbox.entries().isEmpty)
        #expect(await broken.cache.knows(cidPersist) == false)
        await #expect(throws: LocalStoreError.storageUnavailable) { try await broken.cache.merge([serverPersist("x", second: 1)], in: cidPersist) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(repo.storeCalls.isEmpty, "Nada se envía sin estar guardado")

        // Se recupera (por ejemplo, tras liberar espacio): la siguiente petición crea la carpeta y persiste.
        io.failDirectories(nil)
        let healthy = sessions.session(for: alicePersist)
        #expect(healthy.storageProblem == nil)
        let entry = try await healthy.engine.send(outgoingPersist("ya se guarda"))
        let reopened = FileOutboxStore(me: alicePersist, identityDirectory: root.appendingPathComponent(alicePersist.rawValue, isDirectory: true))
        #expect(await reopened.entries().map(\.id).contains(entry.id), "Está en disco, no en memoria")
        #expect(sessions.session(for: alicePersist) === healthy, "Una sola sesión persistente por identidad")
        await healthy.engine.stop()
    }

    @Test("Sin espacio al crear la carpeta → insufficientStorage, con el mismo bloqueo")
    func diskFullOnDirectory() async {
        let io = FaultyFileIO()
        io.failDirectories(.diskFull)
        let session = MessagingSessions.onDisk(repository: ScriptedMessageRepository(), network: AlwaysOnline(), root: temporaryRoot(), io: io)
            .session(for: alicePersist)
        #expect(session.storageProblem == .insufficientStorage)
        await #expect(throws: LocalStoreError.insufficientStorage) { try await session.engine.send(outgoingPersist("sin espacio")) }
    }

    @Test("El sincronizador sin almacenamiento informa el problema y el cursor no avanza")
    func synchronizerReportsUnavailable() async throws {
        let repo = ScriptedMessageRepository()
        _ = try await repo.base.store(outgoingPersist("del servidor", from: bobPersist))
        let session = MessagingSession.unavailable(me: alicePersist, repository: repo, reason: .storageUnavailable)
        let sync = session.synchronizer(for: cidPersist)
        try? await sync.catchUp()
        #expect(await sync.status == .storageProblem(.storageUnavailable))
        #expect(await session.cache.syncedThrough(cidPersist) == nil)
    }
}
