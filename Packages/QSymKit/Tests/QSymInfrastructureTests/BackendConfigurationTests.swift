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

    // MARK: Política de compilación (Info.plist), base de la compilación distribuida

    /// Info.plist de una compilación Release (Config/QSym-Info.plist con sus ajustes).
    private var releaseInfo: [String: Any] { [
        "CFBundleIdentifier": "com.lfaz.qsym",
        "QSymBackend": "remote",
        "QSymBackendOverridable": "NO",
        "QSymExpectedFirebaseProject": "lfaz-qsym-dev",
    ] }

    private func validPlist(project: String = "lfaz-qsym-dev", bundle: String = "com.lfaz.qsym") throws -> URL {
        try plist([
            "GOOGLE_APP_ID": "1:111111111111:ios:aaaaaaaaaaaaaaaa", "GCM_SENDER_ID": "111111111111",
            "API_KEY": "fictitious-test-value", "PROJECT_ID": project, "BUNDLE_ID": bundle,
        ])
    }

    @Test("Release: remoto sin ninguna variable de entorno")
    func releaseRemoteWithoutEnvironment() throws {
        let url = try validPlist()
        let policy = BuildBackendPolicy(infoDictionary: releaseInfo)
        #expect(policy == BuildBackendPolicy(defaultBackend: "remote", allowsEnvironmentOverride: false,
                                             expectedFirebaseProject: "lfaz-qsym-dev", bundleIdentifier: "com.lfaz.qsym"))
        #expect(try BackendConfigurationResolver.resolve(environment: [:], policy: policy, googleServiceInfoURL: url)
                == .remote(googleServiceInfoPath: url.path, projectID: "lfaz-qsym-dev"))
    }

    @Test("Release: las variables de entorno no cambian el backend", arguments: ["local", "emulator", "remote"])
    func releaseIgnoresEnvironment(_ value: String) throws {
        let url = try validPlist()
        let env = ["QSYM_BACKEND": value, "QSYM_EMULATOR_HOST": "127.0.0.1", "QSYM_FIREBASE_PROJECT_ID": "demo-x"]
        #expect(try BackendConfigurationResolver.resolve(environment: env, policy: BuildBackendPolicy(infoDictionary: releaseInfo),
                                                         googleServiceInfoURL: url)
                == .remote(googleServiceInfoPath: url.path, projectID: "lfaz-qsym-dev"))
    }

    @Test("Release: un backend no remoto en el Info.plist es un error, nunca local")
    func releaseRequiresRemote() {
        var info = releaseInfo; info["QSymBackend"] = "local"
        #expect(throws: BackendConfigurationError.distributionRequiresRemote("local")) {
            try BackendConfigurationResolver.resolve(environment: [:], policy: BuildBackendPolicy(infoDictionary: info), googleServiceInfoURL: nil)
        }
        info["QSymBackend"] = "emulator"
        #expect(throws: BackendConfigurationError.distributionRequiresRemote("emulator")) {
            try BackendConfigurationResolver.resolve(environment: [:], policy: BuildBackendPolicy(infoDictionary: info), googleServiceInfoURL: nil)
        }
    }

    @Test("Release: plist de otro proyecto o de otra app se rechaza")
    func releaseRejectsWrongPlist() throws {
        let policy = BuildBackendPolicy(infoDictionary: releaseInfo)
        let other = try validPlist(project: "otro-proyecto")
        #expect(throws: BackendConfigurationError.unexpectedFirebaseProject(expected: "lfaz-qsym-dev", found: "otro-proyecto")) {
            try BackendConfigurationResolver.resolve(environment: [:], policy: policy, googleServiceInfoURL: other)
        }
        let otherApp = try validPlist(bundle: "com.lfaz.isocaus")
        #expect(throws: BackendConfigurationError.bundleIdentifierMismatch(expected: "com.lfaz.qsym", found: "com.lfaz.isocaus")) {
            try BackendConfigurationResolver.resolve(environment: [:], policy: policy, googleServiceInfoURL: otherApp)
        }
        #expect(throws: BackendConfigurationError.missingGoogleServiceInfo) {
            try BackendConfigurationResolver.resolve(environment: [:], policy: policy, googleServiceInfoURL: nil)
        }
    }

    @Test("La anulación solo se admite con un «sí» inequívoco", arguments: [
        ("YES", true), ("true", true), ("1", true), ("NO", false), ("", false), ("$(QSYM_BACKEND_OVERRIDABLE)", false), ("quizá", false),
    ])
    func overridableParsing(_ raw: String, _ expected: Bool) {
        #expect(BuildBackendPolicy(infoDictionary: ["QSymBackendOverridable": raw]).allowsEnvironmentOverride == expected)
    }

    @Test("Debug: el entorno puede elegir backend; sin claves se comporta como desarrollo")
    func debugPolicy() throws {
        let debug = BuildBackendPolicy(infoDictionary: ["QSymBackend": "local", "QSymBackendOverridable": "YES",
                                                        "QSymExpectedFirebaseProject": "lfaz-qsym-dev"])
        #expect(try BackendConfigurationResolver.resolve(environment: [:], policy: debug, googleServiceInfoURL: nil) == .local)
        #expect(try BackendConfigurationResolver.resolve(environment: ["QSYM_BACKEND": "emulator"], policy: debug, googleServiceInfoURL: nil)
                == .emulator(EmulatorEndpoint()))
        #expect(BuildBackendPolicy(infoDictionary: nil) == .development)
        #expect(BuildBackendPolicy(infoDictionary: ["QSymBackend": "$(QSYM_DEFAULT_BACKEND)"]).defaultBackend == "")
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
