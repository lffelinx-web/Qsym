import FirebaseFirestore
import Foundation
import Testing
import QSymCore
@testable import QSymIdentity
@testable import QSymInfrastructure
import QSymMessaging

/// C2 · Mensajería en tiempo real contra Firebase Emulator Suite con el BORRADOR de reglas 001-C.
/// Cada participante es un cliente aislado (su propia instancia de Firebase, sesión anónima e
/// identidad ficticia). Los textos son ficticios.
@Suite("C2 · Mensajería en tiempo real (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled))
struct MessagingIntegrationTests {
    struct Peer {
        let services: FirebaseServices
        let profile: IdentityProfile
        let identities: FirebaseIdentityRepository
        let messages: FirestoreMessageRepository
        var id: QSymID { profile.qsymID }

        func message(_ text: String, in cid: ConversationID, id: MessageID = ULIDGenerator.shared.next()) throws -> OutgoingMessage {
            OutgoingMessage(id: id, conversationID: cid, senderID: self.id, body: try MessageBody(text))
        }
    }

    static func peer(_ name: String) async throws -> Peer {
        let services = try Clients.make("c2\(name)\(UUID().uuidString.prefix(6))")
        let identities = FirebaseIdentityRepository(services: services)
        let profile = try await identities.createIdentity(username: Clients.username("c2\(name.prefix(6))"), displayName: DisplayName("C2 \(name)"))
        return Peer(services: services, profile: profile, identities: identities, messages: FirestoreMessageRepository(services: services))
    }

    /// Dos participantes y su conversación, abierta por el primero.
    static func pair(_ a: String, _ b: String) async throws -> (Peer, Peer, ConversationID) {
        #expect(await Integration.awaitFirestoreReachable() == .reachable)
        let alice = try await peer(a), bob = try await peer(b)
        let conversation = try await FirestoreConversationRepository(services: alice.services).openDirectConversation(me: alice.id, with: bob.id)
        return (alice, bob, conversation.id)
    }

    /// Documentos reales de mensajes (lectura administrativa del emulador).
    static func stored(_ cid: ConversationID) async throws -> [EmulatorAdmin.Document] {
        try await EmulatorAdmin.documents("conversations/\(cid.rawValue)/messages")
    }

    /// Todos los mensajes del servidor en orden, página a página (lectura de un miembro).
    static func serverTimeline(_ peer: Peer, _ cid: ConversationID) async throws -> [ServerMessage] {
        var all: [ServerMessage] = []
        var cursor: MessageCursor?
        while true {
            let page = try await peer.messages.page(in: cid, after: cursor, limit: 25)
            all += page.messages
            cursor = page.messages.last?.cursor ?? cursor
            if page.isComplete { return all }
        }
    }

    // MARK: 1 · Bidireccional

    @Test("Comunicación bidireccional entre dos clientes independientes, byte a byte")
    func bidirectional() async throws {
        let (a, b, cid) = try await Self.pair("ida", "vuelta")
        let inboxA = Inbox(), inboxB = Inbox()
        await inboxA.start(a.messages, cid)
        await inboxB.start(b.messages, cid)
        let syncedA = await inboxA.waitSynced(), syncedB = await inboxB.waitSynced()
        #expect(syncedA && syncedB)

        let hello = try a.message("Hola, B 👋", in: cid)
        let helloReceipt = try await a.messages.store(hello)
        #expect(await inboxB.waitFor([hello.id]))
        let reply = try b.message("Hola, A. Recibido ✅", in: cid)
        let replyReceipt = try await b.messages.store(reply)
        #expect(await inboxA.waitFor([reply.id, hello.id]))
        #expect(await inboxB.waitFor([reply.id]))

        let atB = try #require(await inboxB.message(hello.id)), atA = try #require(await inboxA.message(reply.id))
        #expect(atB.body.hasSameUTF8Bytes(as: hello.body.text) && atB.senderID == a.id)
        #expect(atA.body.hasSameUTF8Bytes(as: reply.body.text) && atA.senderID == b.id)
        #expect(atB.serverCreatedAt == helloReceipt.serverCreatedAt, "El recibo trae la misma hora que ve el otro lado")
        #expect(atA.serverCreatedAt == replyReceipt.serverCreatedAt)
        #expect(helloReceipt.outcome == .stored && replyReceipt.outcome == .stored)
        #expect(try await Self.stored(cid).count == 2)
        await inboxA.stop(); await inboxB.stop()
    }

    // MARK: 2 · Orden idéntico y cero duplicados

    @Test("Envíos alternos y simultáneos → orden final idéntico en los dos lados y cero duplicados")
    func orderAndDuplicates() async throws {
        let (a, b, cid) = try await Self.pair("orden", "par")
        let inboxA = Inbox(), inboxB = Inbox()
        await inboxA.start(a.messages, cid)
        await inboxB.start(b.messages, cid)
        let syncedA = await inboxA.waitSynced(), syncedB = await inboxB.waitSynced()
        #expect(syncedA && syncedB)

        var sent: [MessageID: (OutgoingMessage, StoreReceipt)] = [:]
        // 10 alternos.
        for i in 0..<10 {
            let sender = i.isMultiple(of: 2) ? a : b
            let message = try sender.message("alterno \(i) de \(sender.profile.displayName.rawValue)", in: cid)
            sent[message.id] = (message, try await sender.messages.store(message))
        }
        // 20 simultáneos: 10 de cada lado a la vez.
        let burst = try (0..<20).map { i in
            let sender = i.isMultiple(of: 2) ? a : b
            return (sender, try sender.message("simultáneo \(i)", in: cid))
        }
        let results = await withTaskGroup(of: (OutgoingMessage, Result<StoreReceipt, MessagingError>).self) { group in
            for (sender, message) in burst {
                group.addTask {
                    do throws(MessagingError) { return (message, .success(try await sender.messages.store(message))) }
                    catch { return (message, .failure(error)) }
                }
            }
            return await group.reduce(into: [(OutgoingMessage, Result<StoreReceipt, MessagingError>)]()) { $0.append($1) }
        }
        for (message, result) in results {
            switch result {
            case .success(let receipt): sent[message.id] = (message, receipt)
            case .failure(let error): Issue.record("Envío simultáneo fallido: \(error)")
            }
        }
        let ids = Array(sent.keys)
        #expect(ids.count == 30)
        let allAtA = await inboxA.waitFor(ids, timeout: .seconds(30)), allAtB = await inboxB.waitFor(ids, timeout: .seconds(30))
        #expect(allAtA && allAtB)

        let timelineA = await inboxA.timeline(me: a.id).map(\.id)
        let timelineB = await inboxB.timeline(me: b.id).map(\.id)
        let server = try await Self.serverTimeline(a, cid)
        #expect(timelineA == timelineB, "Mismo orden en los dos lados")
        #expect(timelineA == server.map(\.id), "Y el mismo que orderBy(createdAt, __name__) en el servidor")
        #expect(Set(timelineA).count == timelineA.count && timelineA.count == 30)

        // Cero duplicados: un documento por mensaje en el servidor.
        let documents = try await Self.stored(cid)
        #expect(documents.count == 30 && Set(documents.map(\.id)) == Set(ids.map(\.rawValue)))
        // «sent» solo con hora del servidor: cada recibo coincide con la hora guardada.
        let receiptsMatch = server.allSatisfy { sent[$0.id]?.1.serverCreatedAt == $0.serverCreatedAt && sent[$0.id]?.1.outcome == .stored }
        #expect(receiptsMatch)
        let bytesMatch = server.allSatisfy { sent[$0.id]?.0.body.text.hasSameUTF8Bytes(as: $0.body) == true }
        #expect(bytesMatch)
        print("EVIDENCIA C2 orden: 10 alternos + 20 simultáneos → \(documents.count) documentos, \(Set(timelineA).count) únicos, orden A = B = servidor: \(timelineA == timelineB && timelineA == server.map(\.id))")
        await inboxA.stop(); await inboxB.stop()
    }

    // MARK: 3 · Idempotencia y colisiones

    @Test("Reenvío con el mismo ID y contenido → alreadyStored con la misma hora; un solo documento")
    func resendIsAlreadyStored() async throws {
        let (a, _, cid) = try await Self.pair("reenv", "io")
        let message = try a.message("Mensaje reenviado", in: cid)
        let first = try await a.messages.store(message)
        let second = try await a.messages.store(message)
        // Desde una instancia nueva del repositorio (como tras perder la confirmación).
        let third = try await FirestoreMessageRepository(services: a.services).store(message)
        #expect(first.outcome == .stored)
        #expect(second == StoreReceipt(outcome: .alreadyStored, serverCreatedAt: first.serverCreatedAt))
        #expect(third == second)
        #expect(try await Self.stored(cid).count == 1)
    }

    @Test("Dos transacciones del mismo mensaje en paralelo → un documento y la misma hora (§16.1)")
    func parallelTransactionsSameMessage() async throws {
        let (a, _, cid) = try await Self.pair("para", "lelo")
        let message = try a.message("Dos transacciones a la vez", in: cid)
        let other = FirestoreMessageRepository(services: a.services)
        async let r1 = a.messages.store(message)
        async let r2 = other.store(message)
        let (one, two) = try await (r1, r2)
        #expect(one.serverCreatedAt == two.serverCreatedAt)
        let outcomes = [one.outcome, two.outcome]
        #expect(outcomes.contains(.stored), "Una de las dos crea; la otra reconcilia")
        #expect(try await Self.stored(cid).count == 1)
        print("EVIDENCIA C2 transacciones paralelas: \(one.outcome) + \(two.outcome), 1 documento")
    }

    @Test("Colisión de ID con contenido diferente (también NFC frente a NFD u otro remitente) → idCollision; el original no cambia")
    func collisionRejected() async throws {
        let (a, b, cid) = try await Self.pair("coli", "sion")
        let id = ULIDGenerator.shared.next()
        let nfc = "Caf\u{E9} con se\u{F1}or", nfd = "Cafe\u{301} con sen\u{303}or"
        #expect(nfc == nfd && Array(nfc.utf8) != Array(nfd.utf8))
        _ = try await a.messages.store(try a.message(nfc, in: cid, id: id))
        await #expect(throws: MessagingError.idCollision) { try await a.messages.store(try a.message(nfd, in: cid, id: id)) }
        await #expect(throws: MessagingError.idCollision) { try await a.messages.store(try a.message("Otro texto", in: cid, id: id)) }
        await #expect(throws: MessagingError.idCollision) { try await b.messages.store(try b.message(nfc, in: cid, id: id)) }
        let documents = try await Self.stored(cid)
        #expect(documents.count == 1)
        let storedBytes = documents.first?.fields["body"].map { Array($0.utf8) }
        #expect(storedBytes == Array(nfc.utf8))
        #expect(documents.first?.fields["senderId"] == a.id.rawValue)
    }

    // MARK: 4 · Bytes UTF-8 exactos

    @Test("Comparación exacta de bytes UTF-8 de extremo a extremo (página y en vivo)")
    func exactBytes() async throws {
        let (a, b, cid) = try await Self.pair("bytes", "utf8")
        let inboxB = Inbox()
        await inboxB.start(b.messages, cid)
        #expect(await inboxB.waitSynced())
        let texts = [
            "a",
            "Caf\u{E9}", "Cafe\u{301}",
            "👨‍👩‍👧‍👦 🇪🇸 🏳️‍🌈 👍🏽",
            "\u{2067}مرحبا\u{2069} y \u{200F}שלום\u{200E}",
            "Línea 1\n\tLínea 2\r\nfin",
            "Z\u{335}\u{30C}a\u{300}\u{301}\u{302}",
            String(repeating: "\u{1D538}", count: 4_096), // 16 384 bytes exactos
        ]
        var ids: [MessageID] = []
        for text in texts {
            let message = try a.message(text, in: cid)
            #expect(message.body.utf8Bytes == Array(text.utf8), "El cliente no altera el texto")
            _ = try await a.messages.store(message)
            ids.append(message.id)
        }
        #expect(await inboxB.waitFor(ids))
        let paged = try await Self.serverTimeline(b, cid)
        for (id, text) in zip(ids, texts) {
            let liveBytes = await inboxB.message(id).map { Array($0.body.utf8) }
            let pagedBytes = paged.first(where: { $0.id == id }).map { Array($0.body.utf8) }
            #expect(liveBytes == Array(text.utf8))
            #expect(pagedBytes == Array(text.utf8))
        }
        let documents = try await Self.stored(cid)
        #expect(documents.count == texts.count)
        await inboxB.stop()
    }

    // MARK: 5 · Terceros y suplantación

    @Test("Terceros: sin lectura ni escritura; nadie suplanta al remitente ni edita o borra")
    func thirdPartiesDenied() async throws {
        let (a, b, cid) = try await Self.pair("dueno", "par")
        let c = try await Self.peer("intruso")
        let original = try a.message("Solo para B", in: cid)
        _ = try await a.messages.store(original)
        let messagesRef = c.services.firestore.collection("conversations").document(cid.rawValue).collection("messages")

        // Lectura ajena: página, documento y en vivo.
        await #expect(throws: MessagingError.notAllowed) { try await c.messages.page(in: cid, after: nil, limit: 10) }
        await #expect(throws: MessagingError.notAllowed) { try await c.messages.page(in: cid, before: nil, limit: 10) }
        await expectDenied { _ = try await messagesRef.document(original.id.rawValue).getDocument(source: .server) }
        var live = c.messages.live(in: cid, after: nil).makeAsyncIterator()
        await #expect(throws: MessagingError.notAllowed) { _ = try await live.next() }

        // Escritura ajena: como sí mismo (el cliente lo impide y, sin cliente, las reglas también).
        await #expect(throws: MessagingError.notAllowed) { try await c.messages.store(OutgoingMessage(id: ULIDGenerator.shared.next(), conversationID: cid, senderID: c.id, body: try MessageBody("hola"))) }
        func raw(_ sender: QSymID, _ body: String = "x") -> [String: Any] {
            ["senderId": sender.rawValue, "body": body, "clientCreatedAt": Timestamp(date: Date()), "createdAt": FieldValue.serverTimestamp()]
        }
        await expectDenied { try await messagesRef.document(ULIDGenerator.shared.next().rawValue).setData(raw(c.id)) }
        // Suplantación del remitente: C dice ser A; y A, miembro, dice ser B.
        await expectDenied { try await messagesRef.document(ULIDGenerator.shared.next().rawValue).setData(raw(a.id)) }
        let aRef = a.services.firestore.collection("conversations").document(cid.rawValue).collection("messages")
        await expectDenied { try await aRef.document(ULIDGenerator.shared.next().rawValue).setData(raw(b.id)) }
        // Sin update ni delete, ni siquiera del propio mensaje.
        await expectDenied { try await aRef.document(original.id.rawValue).updateData(["body": "editado"]) }
        await expectDenied { try await aRef.document(original.id.rawValue).delete() }
        // La regla del servidor también rechaza U+0000, vacío, más de 16 384 bytes e ID no válido.
        await expectDenied { try await aRef.document(ULIDGenerator.shared.next().rawValue).setData(raw(a.id, "a\u{0}b")) }
        await expectDenied { try await aRef.document(ULIDGenerator.shared.next().rawValue).setData(raw(a.id, "")) }
        await expectDenied { try await aRef.document(ULIDGenerator.shared.next().rawValue).setData(raw(a.id, String(repeating: "a", count: 16_385))) }
        await expectDenied { try await aRef.document("80000000000000000000000000").setData(raw(a.id)) }

        let documents = try await Self.stored(cid)
        #expect(documents.count == 1 && documents.first?.fields["body"] == "Solo para B")
    }

    // MARK: 6 · Latencia

    @Test("Latencia p95 ≤ 2 s en el emulador, medida aparte de la preparación del entorno")
    func latency() async throws {
        let setupStart = ContinuousClock.now
        let (a, b, cid) = try await Self.pair("lat", "encia")
        let inboxB = Inbox()
        await inboxB.start(b.messages, cid)
        #expect(await inboxB.waitSynced())
        // Calentamiento: no se mide.
        for i in 0..<2 {
            let warm = try a.message("calentamiento \(i)", in: cid)
            _ = try await a.messages.store(warm)
            #expect(await inboxB.waitFor([warm.id]))
        }
        let setup = ContinuousClock.now - setupStart

        var endToEnd: [Duration] = [], roundTrip: [Duration] = []
        for i in 0..<30 {
            let message = try a.message("medida \(i)", in: cid)
            let start = ContinuousClock.now
            _ = try await a.messages.store(message)
            roundTrip.append(ContinuousClock.now - start)
            #expect(await inboxB.waitFor([message.id]))
            if let arrival = await inboxB.arrival(message.id) { endToEnd.append(arrival - start) }
        }
        #expect(endToEnd.count == 30)
        let e2e = Percentiles(endToEnd), store = Percentiles(roundTrip)
        print("EVIDENCIA C2 latencia (emulador, 30 mensajes A→B, sin la preparación): extremo a extremo p50 \(e2e.p50) · p95 \(e2e.p95) · máx \(e2e.maximum); store (transacción + relectura) p50 \(store.p50) · p95 \(store.p95) · máx \(store.maximum); preparación aparte \(Percentiles.format(setup))")
        #expect(e2e.p95Duration <= .seconds(2), "p95 extremo a extremo: \(e2e.p95)")
        await inboxB.stop()
    }

    // MARK: 7 · Identidades

    @Test("Las identidades usadas se conservan intactas tras enviar mensajes")
    func identitiesPreserved() async throws {
        let (a, b, cid) = try await Self.pair("conser", "va")
        _ = try await a.messages.store(try a.message("hola", in: cid))
        _ = try await b.messages.store(try b.message("adiós", in: cid))
        #expect(try await a.identities.restoreSession() == .identity(a.profile))
        #expect(try await b.identities.restoreSession() == .identity(b.profile))
        for peer in [a, b] {
            let counts = try await EmulatorAdmin.counts(qsymId: peer.id.rawValue, username: peer.profile.username.rawValue)
            #expect(counts.accounts == 1 && counts.profilesWithUsername == 1 && counts.reservations == 1)
        }
    }

    private func expectDenied(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            Issue.record("La operación debía ser rechazada por las reglas")
        } catch {
            let ns = error as NSError
            #expect(ns.domain == FirestoreErrorDomain && ns.code == FirestoreErrorCode.Code.permissionDenied.rawValue, "\(ns)")
        }
    }
}

/// Lo que un `Inbox` había recibido en UN instante: la aserción y el registro deben usar el mismo valor.
struct InboxObservation: Sendable, CustomStringConvertible {
    /// Solo para comparar: nunca se imprimen.
    let ids: Set<MessageID>
    /// Tamaño de cada lote recibido, en orden (incluye lotes vacíos).
    let batchSizes: [Int]
    var messageCount: Int { ids.count }
    var isEmpty: Bool { ids.isEmpty }
    /// Un lote vacío es una instantánea sin documentos: no entrega ningún mensaje.
    var emptyBatches: Int { batchSizes.filter { $0 == 0 }.count }
    var batchesWithMessages: Int { batchSizes.count - emptyBatches }
    var description: String { "\(batchesWithMessages) lotes con mensajes, \(emptyBatches) lotes vacíos, \(messageCount) mensajes distintos" }
}

/// Recepción en vivo de un participante: fusiona por ID y anota la llegada de cada mensaje.
actor Inbox {
    private var messages: [MessageID: ServerMessage] = [:]
    private var arrivals: [MessageID: ContinuousClock.Instant] = [:]
    private var synced = false
    private var failure: MessagingError?
    private var task: Task<Void, Never>?
    private var batchSizes: [Int] = []

    /// `onBatch` (opcional) recibe cada lote en el momento en que llega, para comprobaciones por evento (I-14).
    func start(_ repository: FirestoreMessageRepository, _ cid: ConversationID,
               onBatch: (@Sendable ([ServerMessage]) -> Void)? = nil) {
        let stream = repository.live(in: cid, after: nil)
        task = Task { [weak self] in
            do throws(MessagingError) {
                for try await batch in stream { onBatch?(batch); await self?.consume(batch) }
            } catch {
                await self?.fail(error)
            }
        }
    }

    func stop() { task?.cancel() }

    /// Detiene la escucha y sigue su retirada por fases, con un límite global (ver `ListenerRemoval`).
    func remove(from services: FirebaseServices, limit: Duration = ListenerRemoval.limit) async -> ListenerRemovalReport {
        let task = self.task
        return await ListenerRemoval.run(
            limit: limit,
            cancel: { task?.cancel() },
            consumerEnd: { _ = await task?.value },
            sdkBarrier: ListenerRemoval.firestoreBarrier(services)
        )
    }

    /// Fotografía consistente: los dos valores se leen en el mismo turno del actor.
    func observation() -> InboxObservation { InboxObservation(ids: Set(messages.keys), batchSizes: batchSizes) }
    /// Error con el que terminó la escucha, si terminó con error (I-14: denegación explícita del servidor).
    var lastFailure: MessagingError? { failure }

    private func consume(_ batch: [ServerMessage]) {
        let now = ContinuousClock.now
        synced = true
        batchSizes.append(batch.count)
        for message in batch where messages[message.id] == nil {
            messages[message.id] = message
            arrivals[message.id] = now
        }
    }

    private func fail(_ error: MessagingError) { failure = error }

    var isEmpty: Bool { messages.isEmpty }
    func message(_ id: MessageID) -> ServerMessage? { messages[id] }
    func arrival(_ id: MessageID) -> ContinuousClock.Instant? { arrivals[id] }

    func timeline(me: QSymID) -> [TimelineItem] {
        MessageTimeline.items(confirmed: messages.values, outgoing: [], me: me)
    }

    func waitSynced(timeout: Duration = .seconds(20)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !synced, failure == nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return synced
    }

    func waitFor(_ ids: [MessageID], timeout: Duration = .seconds(15)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !ids.allSatisfy({ messages[$0] != nil }), failure == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return ids.allSatisfy { messages[$0] != nil }
    }
}

/// Percentiles por rango más cercano.
struct Percentiles {
    let sorted: [Duration]
    init(_ values: [Duration]) { sorted = values.sorted() }

    private func at(_ p: Double) -> Duration {
        guard !sorted.isEmpty else { return .zero }
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    var p95Duration: Duration { at(0.95) }
    var p50: String { Self.format(at(0.50)) }
    var p95: String { Self.format(at(0.95)) }
    var maximum: String { Self.format(sorted.last ?? .zero) }

    static func format(_ d: Duration) -> String {
        let ms = Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15
        return String(format: "%.0f ms", ms)
    }
}
