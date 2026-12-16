import FirebaseFirestore
import Foundation
import Testing
import QSymCore
@testable import QSymIdentity
@testable import QSymInfrastructure
import QSymMessaging

/// C1 · Conversaciones contra Firebase Emulator Suite con el BORRADOR de reglas 001-C
/// (`firebase.c0-draft.json`: reglas de identidad aprobadas + bloque de mensajería).
/// Cada participante es un cliente aislado con su propia sesión anónima e identidad ficticia.
@Suite("C1 · Conversaciones (integración con emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct ConversationIntegrationTests {
    /// Cliente con identidad ficticia nueva.
    struct Participant {
        let services: FirebaseServices
        let profile: IdentityProfile
        let identities: FirebaseIdentityRepository
        let conversations: FirestoreConversationRepository
        var id: QSymID { profile.qsymID }
    }

    static func participant(_ name: String) async throws -> Participant {
        let services = try Clients.make("c1\(name)\(UUID().uuidString.prefix(6))")
        let identities = FirebaseIdentityRepository(services: services)
        let profile = try await identities.createIdentity(username: Clients.username("c1\(name.prefix(6))"), displayName: DisplayName("C1 \(name)"))
        return Participant(services: services, profile: profile, identities: identities, conversations: FirestoreConversationRepository(services: services))
    }

    /// Documentos reales de `conversations` con ese ID (lectura administrativa del emulador).
    static func storedCount(_ id: ConversationID) async throws -> Int {
        try await EmulatorAdmin.documents("conversations").filter { $0.id == id.rawValue }.count
    }

    @Test("10 aperturas concurrentes con el SDK desde los dos lados → 10 éxitos y un único documento")
    func concurrentOpens() async throws {
        #expect(await Integration.awaitFirestoreReachable() == .reachable)
        let a = try await Self.participant("alice"), b = try await Self.participant("bob")
        let results = await withTaskGroup(of: Result<DirectConversation, MessagingError>.self) { group in
            for i in 0..<10 {
                let (me, other) = i.isMultiple(of: 2) ? (a, b) : (b, a)
                group.addTask {
                    do throws(MessagingError) {
                        return .success(try await me.conversations.openDirectConversation(me: me.id, with: other.id))
                    } catch { return .failure(error) }
                }
            }
            return await group.reduce(into: [Result<DirectConversation, MessagingError>]()) { $0.append($1) }
        }
        let opened = results.compactMap { try? $0.get() }
        let failures = results.compactMap { if case .failure(let e) = $0 { e } else { nil } }
        #expect(opened.count == 10, "Fallos: \(failures)")
        #expect(Set(opened.map(\.id)).count == 1)
        let id = try DirectConversationID.make(a.id, b.id)
        let allCanonical = opened.allSatisfy { $0.id == id && $0.members.count == 2 && $0.createdAt != nil }
        #expect(allCanonical)
        #expect(Set(opened.map(\.createdAt)).count == 1, "Todas devuelven el mismo documento confirmado")
        #expect(try await Self.storedCount(id) == 1)
        print("EVIDENCIA C1 concurrencia: 10 aperturas → \(opened.count) éxitos, \(try await Self.storedCount(id)) documento \(id.rawValue.prefix(8))…")
    }

    @Test("Identificador canónico e independiente de quién abre; la existente se recupera igual")
    func canonicalAndRecovered() async throws {
        let a = try await Self.participant("ana"), b = try await Self.participant("ben")
        let fromA = try await a.conversations.openDirectConversation(me: a.id, with: b.id)
        let fromB = try await b.conversations.openDirectConversation(me: b.id, with: a.id)
        #expect(fromA == fromB)
        #expect(fromA.id == (try DirectConversationID.make(b.id, a.id)))
        #expect(fromA.createdBy == a.id, "La crea quien la abre primero; después solo se recupera")

        // Recuperación con una instancia nueva del repositorio y desde la lista.
        let again = try await FirestoreConversationRepository(services: a.services).openDirectConversation(me: a.id, with: b.id)
        #expect(again == fromA)
        // La primera instantánea puede venir de la caché local; se espera a la que contiene la conversación.
        var list = b.conversations.conversations(of: b.id).makeAsyncIterator()
        var listed: [DirectConversation]? = try await list.next()
        if listed?.isEmpty == true { listed = try await list.next() }
        #expect(listed?.map(\.id) == [fromA.id])
        #expect(try await Self.storedCount(fromA.id) == 1)
    }

    @Test("Terceros: no pueden leer, abrir ni crear la conversación ajena, ni verla en su lista")
    func thirdPartyDenied() async throws {
        let a = try await Self.participant("amy"), b = try await Self.participant("bill"), c = try await Self.participant("carl")
        let conversation = try await a.conversations.openDirectConversation(me: a.id, with: b.id)

        // Lectura directa del documento ajeno.
        await expectDenied { _ = try await c.services.firestore.collection("conversations").document(conversation.id.rawValue).getDocument(source: .server) }
        // Abrir A–B haciéndose pasar por A.
        await #expect(throws: MessagingError.notAllowed) { try await c.conversations.openDirectConversation(me: a.id, with: b.id) }
        // Crear directamente un documento A–C que dice ser de A.
        let fake = try DirectConversationID.make(a.id, c.id)
        let members = try DirectConversationID.ordered(a.id, c.id)
        await expectDenied {
            try await c.services.firestore.collection("conversations").document(fake.rawValue)
                .setData(["members": [members.0.rawValue, members.1.rawValue], "createdBy": a.id.rawValue, "createdAt": FieldValue.serverTimestamp()])
        }
        // La lista de C no contiene la conversación A–B.
        var list = c.conversations.conversations(of: c.id).makeAsyncIterator()
        #expect(try await list.next() == [])
        #expect(try await Self.storedCount(fake) == 0)
    }

    @Test("Imposible consigo mismo o con una identidad inexistente; no se escribe nada")
    func impossibleConversations() async throws {
        let a = try await Self.participant("solo")
        await #expect(throws: MessagingError.selfConversation) { try await a.conversations.openDirectConversation(me: a.id, with: a.id) }
        let ghost = try QSymIDGenerator().next()
        await #expect(throws: MessagingError.participantNotFound) { try await a.conversations.openDirectConversation(me: a.id, with: ghost) }
        #expect(try await Self.storedCount(DirectConversationID.make(a.id, ghost)) == 0)
    }

    @Test("Las identidades usadas se conservan intactas tras abrir conversaciones")
    func identitiesPreserved() async throws {
        let a = try await Self.participant("keepa"), b = try await Self.participant("keepb")
        _ = try await a.conversations.openDirectConversation(me: a.id, with: b.id)
        #expect(try await a.identities.restoreSession() == .identity(a.profile))
        #expect(try await b.identities.restoreSession() == .identity(b.profile))
        let counts = try await EmulatorAdmin.counts(qsymId: a.id.rawValue, username: a.profile.username.rawValue)
        #expect(counts.accounts == 1 && counts.profilesWithUsername == 1 && counts.reservations == 1)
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
