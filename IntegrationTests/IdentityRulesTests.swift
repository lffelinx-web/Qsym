import FirebaseFirestore
import Foundation
import Testing
@testable import QSymIdentity
@testable import QSymInfrastructure

/// Pruebas negativas de firebase/firestore.rules mediante escrituras directas
/// (sin pasar por el repositorio), como lo haría un cliente manipulado.
@Suite("Reglas de identidad (emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct IdentityRulesTests {
    struct Fixture {
        let a: FirebaseServices
        let b: FirebaseServices
        let alice: IdentityProfile
        let uidA: String
    }

    /// A tiene identidad; B tiene sesión anónima sin identidad.
    private func fixture(_ tag: String) async throws -> Fixture {
        let a = try Clients.make("rulesA\(tag)"), b = try Clients.make("rulesB\(tag)")
        let alice = try await I20.measure("createIdentity.total") {
            try await FirebaseIdentityRepository(services: a).createIdentity(username: Clients.username("ra"), displayName: DisplayName("Alice"))
        }
        _ = try await I20.measure("fixture.signInAnonymously") { try await b.auth.signInAnonymously() }
        return Fixture(a: a, b: b, alice: alice, uidA: try #require(a.auth.currentUser?.uid))
    }

    private func denied(_ label: String, _ operation: () async throws -> Void) async {
        do {
            try await operation()
            Issue.record("«\(label)» debía ser rechazada")
        } catch {
            let ns = error as NSError
            #expect(ns.domain == FirestoreErrorDomain && ns.code == FirestoreErrorCode.Code.permissionDenied.rawValue, "«\(label)»: \(ns)")
        }
    }

    /// Escritura en lote de una identidad completa o manipulada.
    private func rawIdentityBatch(
        _ s: FirebaseServices,
        qsymId: String,
        username: String,
        displayName: String = "X",
        includeUsername: Bool = true,
        includeAccount: Bool = true,
        extraProfileFields: [String: Any] = [:],
        clientTime: Bool = false
    ) async throws {
        let uid = try #require(s.auth.currentUser?.uid)
        let db = s.firestore
        let time: Any = clientTime ? Timestamp(date: Date()) : FieldValue.serverTimestamp()
        let batch = db.batch()
        if includeAccount {
            batch.setData(["qsymId": qsymId, "createdAt": time], forDocument: db.collection("accounts").document(uid))
        }
        var profile: [String: Any] = ["qsymId": qsymId, "username": username, "displayName": displayName, "createdAt": time]
        profile.merge(extraProfileFields) { _, new in new }
        batch.setData(profile, forDocument: db.collection("profiles").document(qsymId))
        if includeUsername {
            batch.setData(["qsymId": qsymId], forDocument: db.collection("usernames").document(username))
        }
        try await batch.commit()
    }

    private func freshID() -> String { QSymID(bytes: Clients.randomBytes()).rawValue }

    @Test("Sin sesión no se lee ni se escribe nada")
    func unauthenticated() async throws {
        let f = try await fixture("u")
        let anon = try Clients.make("rulesAnon")
        await denied("leer perfil sin sesión") {
            _ = try await anon.firestore.collection("profiles").document(f.alice.qsymID.rawValue).getDocument(source: .server)
        }
        await denied("leer reserva sin sesión") {
            _ = try await anon.firestore.collection("usernames").document(f.alice.username.rawValue).getDocument(source: .server)
        }
        await denied("escribir perfil sin sesión") {
            try await anon.firestore.collection("profiles").document(self.freshID()).setData(["displayName": "x"])
        }
    }

    @Test("Asociación privada: nadie más puede leerla ni escribirla")
    func privateAssociation() async throws {
        let f = try await fixture("p")
        // El propietario sí puede leerla.
        let own = try await f.a.firestore.collection("accounts").document(f.uidA).getDocument(source: .server)
        #expect(own.exists)
        await denied("leer la asociación ajena") {
            _ = try await f.b.firestore.collection("accounts").document(f.uidA).getDocument(source: .server)
        }
        await denied("sobrescribir la asociación ajena") {
            try await f.b.firestore.collection("accounts").document(f.uidA).setData(["qsymId": self.freshID(), "createdAt": FieldValue.serverTimestamp()])
        }
        await denied("listar asociaciones") {
            _ = try await f.b.firestore.collection("accounts").getDocuments(source: .server)
        }
        // El perfil público no contiene el UID.
        let profile = try await f.b.firestore.collection("profiles").document(f.alice.qsymID.rawValue).getDocument(source: .server)
        #expect(Set(profile.data()?.keys.map { $0 } ?? []) == ["qsymId", "username", "displayName", "createdAt"])
    }

    @Test("No se pueden modificar perfiles ajenos ni apropiarse de identidades")
    func foreignProfiles() async throws {
        let f = try await fixture("f")
        let ref = f.b.firestore.collection("profiles").document(f.alice.qsymID.rawValue)
        await denied("cambiar el nombre visible ajeno") { try await ref.updateData(["displayName": "Mallory"]) }
        await denied("reemplazar el perfil ajeno") {
            try await self.rawIdentityBatch(f.b, qsymId: f.alice.qsymID.rawValue, username: Clients.username("steal").rawValue)
        }
        await denied("asociar mi sesión al QSym ID ajeno") {
            try await f.b.firestore.collection("accounts").document(f.b.auth.currentUser!.uid)
                .setData(["qsymId": f.alice.qsymID.rawValue, "createdAt": FieldValue.serverTimestamp()])
        }
        await denied("borrar el perfil ajeno") { try await ref.delete() }
    }

    @Test("No se pueden sobrescribir nombres de usuario reservados por otra identidad")
    func usernameOverwrite() async throws {
        let f = try await fixture("n")
        await denied("sobrescribir la reserva ajena") {
            try await f.b.firestore.collection("usernames").document(f.alice.username.rawValue).setData(["qsymId": self.freshID()])
        }
        await denied("crear identidad completa con un usuario ya reservado") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: f.alice.username.rawValue)
        }
        await denied("borrar la reserva ajena") {
            try await f.b.firestore.collection("usernames").document(f.alice.username.rawValue).delete()
        }
    }

    @Test("Registros incompletos o manipulados se rechazan")
    func manipulated() async throws {
        let f = try await fixture("m")
        await denied("perfil + asociación sin reserva de usuario") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: Clients.username("nores").rawValue, includeUsername: false)
        }
        await denied("perfil + reserva sin asociación") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: Clients.username("noacc").rawValue, includeAccount: false)
        }
        await denied("campo extra en el perfil (UID expuesto)") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: Clients.username("extra").rawValue,
                                            extraProfileFields: ["ownerUid": f.b.auth.currentUser!.uid])
        }
        await denied("nombre de usuario con mayúsculas") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: "Bad_\(Int.random(in: 1000...9999))")
        }
        await denied("nombre de usuario reservado") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: "admin")
        }
        await denied("QSym ID con formato inválido") {
            try await self.rawIdentityBatch(f.b, qsymId: "not-a-valid-id-00", username: Clients.username("badid").rawValue)
        }
        await denied("nombre visible vacío") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: Clients.username("empty").rawValue, displayName: " ")
        }
        await denied("fecha de creación del cliente en lugar de la del servidor") {
            try await self.rawIdentityBatch(f.b, qsymId: self.freshID(), username: Clients.username("time").rawValue, clientTime: true)
        }
        // Comprobación de control: el mismo lote, correcto, sí se acepta.
        try await rawIdentityBatch(f.b, qsymId: freshID(), username: Clients.username("valid").rawValue)
    }

    @Test("Una sesión con identidad no puede crear otra mediante escritura directa")
    func secondIdentityRaw() async throws {
        let f = try await fixture("s")
        await denied("segunda identidad para la misma sesión") {
            try await self.rawIdentityBatch(f.a, qsymId: self.freshID(), username: Clients.username("again").rawValue)
        }
    }

    @Test("El propietario solo puede cambiar su nombre visible")
    func ownProfileUpdates() async throws {
        let f = try await fixture("o")
        let ref = f.a.firestore.collection("profiles").document(f.alice.qsymID.rawValue)
        try await ref.updateData(["displayName": "Alice Renombrada"])
        await denied("cambiar el propio nombre de usuario") { try await ref.updateData(["username": Clients.username("new").rawValue]) }
        await denied("cambiar el propio QSym ID") { try await ref.updateData(["qsymId": self.freshID()]) }
        await denied("añadir campos al propio perfil") { try await ref.updateData(["ownerUid": f.uidA]) }
        await denied("borrar el propio perfil") { try await ref.delete() }
    }

    @Test("Sin enumeración: no se pueden listar perfiles ni nombres de usuario")
    func noListing() async throws {
        let f = try await fixture("l")
        await denied("listar perfiles") { _ = try await f.b.firestore.collection("profiles").getDocuments(source: .server) }
        await denied("listar nombres de usuario") { _ = try await f.b.firestore.collection("usernames").getDocuments(source: .server) }
        await denied("consulta por nombre visible") {
            _ = try await f.b.firestore.collection("profiles").whereField("displayName", isEqualTo: "Alice").getDocuments(source: .server)
        }
    }
}
