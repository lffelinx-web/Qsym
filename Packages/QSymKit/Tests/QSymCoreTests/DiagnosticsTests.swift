import Testing
@testable import QSymCore

@Suite("Diagnóstico: identificador de sesión")
struct SessionIdentifierTests {
    @Test("Oculta el UID: 3 primeros, 2 últimos; nunca el UID completo")
    func masking() {
        let uid = "Ab3xK9mPq2RsT7uVw8Yz1c9x"
        let id = SessionIdentifier(uid: uid)
        #expect(id.masked == "Ab3…9x")
        #expect(!id.masked.contains(uid))
        #expect(!id.fingerprint.contains(String(uid.prefix(4))))
    }

    @Test("La huella es estable para el mismo UID y distinta entre UID")
    func fingerprint() {
        let a = SessionIdentifier(uid: "uid-aaaaaaaaaaaaaaaaaaaa")
        #expect(a.fingerprint == SessionIdentifier(uid: "uid-aaaaaaaaaaaaaaaaaaaa").fingerprint)
        #expect(a.fingerprint != SessionIdentifier(uid: "uid-aaaaaaaaaaaaaaaaaaab").fingerprint)
        #expect(a.fingerprint.range(of: #"^[0-9a-f]{4}·[0-9a-f]{4}$"#, options: .regularExpression) != nil)
    }

    @Test("UID muy corto: no se muestra nada")
    func shortUID() {
        #expect(SessionIdentifier(uid: "abc").masked == "…")
    }
}
