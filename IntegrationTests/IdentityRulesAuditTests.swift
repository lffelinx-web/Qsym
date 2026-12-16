import FirebaseFirestore
import Foundation
import Testing
@testable import QSymIdentity
@testable import QSymInfrastructure

/// Auditoría de reglas del 001-B3: política Unicode en el servidor, escrituras parciales,
/// manipulación de tipos, concurrencia en una misma sesión y enumeración.
@Suite("Auditoría de reglas (emulador)", .serialized, .enabled(if: Integration.isEnabled), .i20)
struct IdentityRulesAuditTests {
    private func isDenied(_ operation: () async throws -> Void) async -> Bool {
        do { try await operation(); return false } catch {
            let ns = error as NSError
            return ns.domain == FirestoreErrorDomain && ns.code == FirestoreErrorCode.Code.permissionDenied.rawValue
        }
    }

    private func owner(_ tag: String) async throws -> (FirebaseServices, IdentityProfile) {
        let s = try Clients.make("audit\(tag)")
        let p = try await I20.measure("createIdentity.total") {
            try await FirebaseIdentityRepository(services: s).createIdentity(username: Clients.username("au"), displayName: DisplayName("Audit"))
        }
        return (s, p)
    }

    @Test("Política Unicode: todo nombre válido en el cliente es válido en el servidor, y el servidor rechaza las clases prohibidas")
    func unicodePolicy() async throws {
        let (s, p) = try await owner("Unicode")
        let ref = s.firestore.collection("profiles").document(p.qsymID.rawValue)

        let clientValid = ["Ada", "Ada Lovelace", "Zoë", "李小龍", "Ada 👩‍💻", "Ada\u{200B}B", String(repeating: "é", count: 40),
                           String(repeating: "👩‍💻", count: 14)] // 14 × 11 bytes = 154 bytes
        for name in clientValid {
            let display = try DisplayName(name)
            #expect(display.rawValue == name, "Vector ya normalizado: \(name)")
            let denied = await isDenied { try await ref.updateData(["displayName": name]) }
            #expect(!denied, "El servidor rechazó un nombre válido en el cliente: \(name.unicodeScalars.map { String($0.value, radix: 16) })")
        }

        let serverForbidden: [(String, String)] = [
            ("vacío", ""), ("espacio inicial", " Ada"), ("espacio final", "Ada "), ("espacio doble", "Ada  B"),
            ("tabulador", "Ada\tB"), ("salto de línea", "Ada\nB"), ("NBSP", "Ada\u{00A0}B"), ("ideográfico", "Ada\u{3000}B"),
            ("separador de línea", "Ada\u{2028}B"), ("BEL", "Ada\u{0007}"), ("DEL", "Ada\u{007F}"), ("NUL", "Ada\u{0000}B"),
            ("RLO", "Ada\u{202E}nimda"), ("RLM", "Ada\u{200F}"), ("LRI", "\u{2066}Ada"),
            ("ALM", "Ada\u{061C}"), ("ALM inicial", "\u{061C}علي"), ("ALM entre cifras", "علي\u{061C}123"), ("161 bytes", String(repeating: "a", count: 161)),
            ("número", "__NUMBER__"), ("mapa", "__MAP__"),
        ]
        for (label, name) in serverForbidden {
            let value: Any = name == "__NUMBER__" ? 42 : name == "__MAP__" ? ["x": "y"] : name
            let denied = await isDenied { try await ref.updateData(["displayName": value]) }
            #expect(denied, "El servidor aceptó un nombre prohibido: \(label)")
            if name != "__NUMBER__" && name != "__MAP__" {
                #expect((try? DisplayName(name))?.rawValue != name, "El cliente tampoco debe aceptar «\(label)» sin normalizar")
            }
        }
        // Límite exacto: 160 bytes se acepta (el cliente lo rechaza por superar 40 grafemas: es más estricto).
        #expect(!(await isDenied { try await ref.updateData(["displayName": String(repeating: "a", count: 160)]) }))
        print("EVIDENCIA Unicode: \(clientValid.count) vectores válidos aceptados; \(serverForbidden.count) prohibidos rechazados")
    }

    @Test("Escrituras parciales de un solo documento se rechazan")
    func partialWrites() async throws {
        let s = try Clients.make("auditPartial")
        let uid = try await s.auth.signInAnonymously().user.uid
        let id = QSymID(bytes: Clients.randomBytes()).rawValue
        let name = try Clients.username("partial").rawValue
        let db = s.firestore
        #expect(await isDenied { try await db.collection("usernames").document(name).setData(["qsymId": id]) })
        #expect(await isDenied { try await db.collection("accounts").document(uid).setData(["qsymId": id, "createdAt": FieldValue.serverTimestamp()]) })
        #expect(await isDenied {
            try await db.collection("profiles").document(id).setData(["qsymId": id, "username": name, "displayName": "P", "createdAt": FieldValue.serverTimestamp()])
        })
        let leftovers = try await EmulatorAdmin.documents("usernames").filter { $0.id == name }
        #expect(leftovers.isEmpty)
    }

    @Test("Tipos manipulados se rechazan")
    func typeConfusion() async throws {
        let s = try Clients.make("auditTypes")
        let uid = try await s.auth.signInAnonymously().user.uid
        let db = s.firestore
        func batch(_ account: [String: Any], _ profile: [String: Any], id: String, name: String) async throws {
            let b = db.batch()
            b.setData(account, forDocument: db.collection("accounts").document(uid))
            b.setData(profile, forDocument: db.collection("profiles").document(id))
            b.setData(["qsymId": id], forDocument: db.collection("usernames").document(name))
            try await b.commit()
        }
        let id = QSymID(bytes: Clients.randomBytes()).rawValue
        let name = try Clients.username("types").rawValue
        let ts = FieldValue.serverTimestamp()
        #expect(await isDenied { try await batch(["qsymId": id, "createdAt": "2026-01-01"], ["qsymId": id, "username": name, "displayName": "T", "createdAt": ts], id: id, name: name) })
        #expect(await isDenied { try await batch(["qsymId": id, "createdAt": ts], ["qsymId": id, "username": name, "displayName": 7, "createdAt": ts], id: id, name: name) })
        #expect(await isDenied { try await batch(["qsymId": id, "createdAt": ts], ["qsymId": id, "username": name, "displayName": "T", "createdAt": ts, "verified": true], id: id, name: name) })
        // Control: el mismo lote correcto se acepta.
        try await batch(["qsymId": id, "createdAt": ts], ["qsymId": id, "username": name, "displayName": "T", "createdAt": ts], id: id, name: name)
    }

    @Test("Una misma sesión no obtiene dos identidades aunque envíe dos registros a la vez")
    func concurrentSameSession() async throws {
        let s = try Clients.make("auditSameUID")
        _ = try await s.auth.signInAnonymously()
        let repo = FirebaseIdentityRepository(services: s)
        let n1 = try Clients.username("twin"), n2 = try Clients.username("twin")
        let d = try DisplayName("Twin")
        async let r1 = attempt { () async throws(IdentityError) -> IdentityProfile in try await repo.createIdentity(username: n1, displayName: d) }
        async let r2 = attempt { () async throws(IdentityError) -> IdentityProfile in try await repo.createIdentity(username: n2, displayName: d) }
        let results = await [r1, r2]
        let winners = results.compactMap { try? $0.get() }
        #expect(winners.count == 1, "\(results)")
        let uid = try #require(s.auth.currentUser?.uid)
        let accounts = try await EmulatorAdmin.documents("accounts").filter { $0.id == uid }
        #expect(accounts.count == 1)
        let reservations = try await EmulatorAdmin.documents("usernames").filter { $0.id == n1.rawValue || $0.id == n2.rawValue }
        #expect(reservations.count == 1, "Solo queda reservado el nombre del registro ganador")
    }

    @Test("Una reserva no puede apuntar al perfil de otra identidad")
    func reservationHijack() async throws {
        let (_, alice) = try await owner("Hijack")
        let b = try Clients.make("auditHijackB")
        _ = try await b.auth.signInAnonymously()
        let denied = await isDenied {
            try await b.firestore.collection("usernames").document(Clients.username("alias").rawValue).setData(["qsymId": alice.qsymID.rawValue])
        }
        #expect(denied)
    }

    @Test("Enumeración: solo existe la consulta exacta (documentado como riesgo residual)")
    func enumeration() async throws {
        let (s, p) = try await owner("Enum")
        // Comprobar si un nombre existe es posible (es la búsqueda exacta, por diseño)…
        let exists = try await s.firestore.collection("usernames").document(p.username.rawValue).getDocument(source: .server).exists
        let missing = try await s.firestore.collection("usernames").document(Clients.username("ghost").rawValue).getDocument(source: .server).exists
        #expect(exists && !missing)
        // …pero no listar, ordenar ni filtrar.
        #expect(await isDenied { _ = try await s.firestore.collection("usernames").limit(to: 1).getDocuments(source: .server) })
        #expect(await isDenied { _ = try await s.firestore.collection("profiles").order(by: "username").limit(to: 1).getDocuments(source: .server) })
        #expect(await isDenied { _ = try await s.firestore.collectionGroup("profiles").getDocuments(source: .server) })
    }
}
