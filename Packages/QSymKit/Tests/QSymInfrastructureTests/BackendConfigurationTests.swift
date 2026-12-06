import Foundation
import Testing
@testable import QSymInfrastructure

@Suite("BackendConfiguration")
struct BackendConfigurationTests {
    private func resolve(_ env: [String: String], plist: URL? = nil) throws(BackendConfigurationError) -> BackendEnvironment {
        try BackendConfigurationResolver.resolve(environment: env, googleServiceInfoURL: plist)
    }

    @Test("Sin variable, el backend es local")
    func defaultIsLocal() throws {
        #expect(try resolve([:]) == .local)
        #expect(try resolve(["QSYM_BACKEND": " Local "]) == .local)
    }

    @Test("Un backend desconocido es un error explícito")
    func unknownBackend() {
        #expect(throws: BackendConfigurationError.unknownBackend("prod")) {
            try resolve(["QSYM_BACKEND": "prod"])
        }
    }

    @Test("El emulador usa valores por defecto seguros")
    func emulatorDefaults() throws {
        let env = try resolve(["QSYM_BACKEND": "emulator"])
        #expect(env == .emulator(EmulatorEndpoint(host: "127.0.0.1", authPort: 9099, firestorePort: 8080, projectID: "demo-qsym")))
        #expect(env.kind == .firebase)
    }

    @Test("El emulador acepta host y puertos personalizados")
    func emulatorCustom() throws {
        let env = try resolve([
            "QSYM_BACKEND": "emulator",
            "QSYM_EMULATOR_HOST": "localhost",
            "QSYM_AUTH_EMULATOR_PORT": "19099",
            "QSYM_FIRESTORE_EMULATOR_PORT": "18080",
            "QSYM_FIREBASE_PROJECT_ID": "demo-other",
        ])
        #expect(env == .emulator(EmulatorEndpoint(host: "localhost", authPort: 19099, firestorePort: 18080, projectID: "demo-other")))
    }

    @Test("El emulador rechaza proyectos que no son demo-*")
    func emulatorRejectsRealProject() {
        #expect(throws: BackendConfigurationError.nonDemoEmulatorProject("qsym-prod")) {
            try resolve(["QSYM_BACKEND": "emulator", "QSYM_FIREBASE_PROJECT_ID": "qsym-prod"])
        }
    }

    @Test("El emulador rechaza puertos inválidos", arguments: ["0", "70000", "abc", "-1"])
    func emulatorRejectsBadPorts(_ port: String) {
        #expect(throws: BackendConfigurationError.invalidEmulatorPort(variable: "QSYM_AUTH_EMULATOR_PORT", value: port)) {
            try resolve(["QSYM_BACKEND": "emulator", "QSYM_AUTH_EMULATOR_PORT": port])
        }
    }

    @Test("El emulador rechaza hosts con caracteres no válidos")
    func emulatorRejectsBadHost() {
        #expect(throws: BackendConfigurationError.invalidEmulatorHost("evil host/")) {
            try resolve(["QSYM_BACKEND": "emulator", "QSYM_EMULATOR_HOST": "evil host/"])
        }
    }

    @Test("El modo remoto sin GoogleService-Info.plist falla explícitamente")
    func remoteMissingPlist() {
        #expect(throws: BackendConfigurationError.missingGoogleServiceInfo) {
            try resolve(["QSYM_BACKEND": "remote"], plist: nil)
        }
        #expect(throws: BackendConfigurationError.missingGoogleServiceInfo) {
            try resolve(["QSYM_BACKEND": "remote"], plist: URL(fileURLWithPath: "/nonexistent/GoogleService-Info.plist"))
        }
    }

    @Test("El modo remoto rechaza un plist ilegible")
    func remoteUnreadable() throws {
        let url = try temporaryFile(contents: Data("not a plist".utf8))
        #expect(throws: BackendConfigurationError.unreadableGoogleServiceInfo) {
            try resolve(["QSYM_BACKEND": "remote"], plist: url)
        }
    }

    @Test("El modo remoto rechaza un plist incompleto")
    func remoteIncomplete() throws {
        let url = try plist(["PROJECT_ID": "qsym-test", "API_KEY": ""])
        #expect(throws: BackendConfigurationError.incompleteGoogleServiceInfo(missingKeys: ["GOOGLE_APP_ID", "GCM_SENDER_ID", "API_KEY", "BUNDLE_ID"])) {
            try resolve(["QSYM_BACKEND": "remote"], plist: url)
        }
    }

    @Test("El modo remoto acepta un plist completo (valores ficticios)")
    func remoteComplete() throws {
        let url = try plist([
            "GOOGLE_APP_ID": "1:111111111111:ios:aaaaaaaaaaaaaaaa",
            "GCM_SENDER_ID": "111111111111",
            "API_KEY": "fictitious-test-value",
            "PROJECT_ID": "qsym-test",
            "BUNDLE_ID": "com.lfaz.qsym",
        ])
        #expect(try resolve(["QSYM_BACKEND": "remote"], plist: url) == .remote(googleServiceInfoPath: url.path, projectID: "qsym-test"))
    }

    @Test("Los errores tienen descripción legible")
    func descriptions() {
        #expect(BackendConfigurationError.missingGoogleServiceInfo.errorDescription?.contains("GoogleService-Info.plist") == true)
    }

    private func plist(_ dict: [String: String]) throws -> URL {
        try temporaryFile(contents: PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0))
    }

    private func temporaryFile(contents: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("GoogleService-Info-\(UUID().uuidString).plist")
        try contents.write(to: url)
        return url
    }
}
