import XCTest

/// Pruebas de interfaz contra el Firebase Emulator Suite.
///
/// Cierran y relanzan **realmente** la app (procesos distintos) para verificar la
/// persistencia de la identidad, el arranque sin conexión y los estados de error.
/// Generan capturas con datos ficticios (adjuntos `keepAlways` del .xcresult).
///
/// Se ejecutan solo con `QSYM_INTEGRATION=1` (en CI: `TEST_RUNNER_QSYM_INTEGRATION=1`).
final class QSymUITests: XCTestCase {
    private static let host = ProcessInfo.processInfo.environment["QSYM_EMULATOR_HOST"] ?? "127.0.0.1"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["QSYM_INTEGRATION"] == "1", "Requiere Firebase Emulator Suite")
    }

    // MARK: Entornos de arranque

    private var online: [String: String] {
        ["QSYM_BACKEND": "emulator", "QSYM_EMULATOR_HOST": Self.host]
    }

    /// Puertos cerrados: Auth y Firestore inalcanzables (conexión rechazada de verdad).
    private var offline: [String: String] {
        online.merging(["QSYM_AUTH_EMULATOR_PORT": "1", "QSYM_FIRESTORE_EMULATOR_PORT": "1"]) { _, new in new }
    }

    @MainActor
    private func launch(_ environment: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = environment
        app.launch()
        return app
    }

    @MainActor
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Escribe en un campo esperando a que tenga el foco del teclado. Evita el fallo intermitente
    /// de XCUITest «Neither element nor any descendant has keyboard focus» (CI 47703104279).
    @MainActor
    private func typeReliably(_ field: XCUIElement, _ text: String) {
        for _ in 0..<4 {
            field.tap()
            let focused = NSPredicate(format: "hasKeyboardFocus == true")
            if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 3) == .completed {
                field.typeText(text)
                return
            }
        }
        XCTFail("El campo \(field.identifier) no obtuvo el foco del teclado")
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func text(_ app: XCUIApplication, _ id: String) -> String {
        let e = element(app, id)
        return e.label.isEmpty ? (e.value as? String ?? "") : e.label
    }

    // MARK: F0 — pantalla de diagnóstico (compilación interna)

    /// Se ejecuta antes que test01 (orden alfabético): en un simulador recién creado no hay
    /// sesión, así que se prueba la creación de la sesión anónima. Si ya la hubiera, se prueba
    /// igualmente la restauración.
    @MainActor
    func test00_DiagnosticsScreen() async throws {
        let diag = online.merging(["QSYM_DIAGNOSTICS": "1"]) { _, new in new }
        let accountsBefore = try await Self.allAccountsCount()

        var app = launch(diag)
        XCTAssertTrue(element(app, "diagnosticsTitle").waitForExistence(timeout: 30), "La compilación de diagnóstico abre el diagnóstico")
        XCTAssertFalse(element(app, "createIdentityTitle").exists, "El diagnóstico sustituye al flujo de identidad")
        XCTAssertTrue(element(app, "diagFirestore").waitForExistence(timeout: 30))
        XCTAssertTrue(text(app, "diagVersion").hasPrefix("0.1.0 ("), "Versión y compilación: \(text(app, "diagVersion"))")
        XCTAssertEqual(text(app, "diagNetwork"), "Disponible")
        XCTAssertEqual(text(app, "diagFirestore"), "Servidor accesible · denegado por reglas",
                       "Las reglas operativas deniegan el sondeo: el servidor responde")

        if text(app, "diagAuth") == "Sin sesión" {
            XCTAssertFalse(element(app, "diagSessionID").exists)
            shot("12-diagnostico-sin-sesion")
            element(app, "diagStartSessionButton").tap()
            XCTAssertTrue(element(app, "diagSessionID").waitForExistence(timeout: 30))
            XCTAssertEqual(text(app, "diagAuth"), "Creada en este arranque")
        } else {
            XCTAssertEqual(text(app, "diagAuth"), "Restaurada del llavero")
        }
        let masked = text(app, "diagSessionID")
        let fingerprint = text(app, "diagFingerprint")
        XCTAssertTrue(masked.contains("…") && masked.count <= 7, "Identificador parcialmente oculto: \(masked)")
        XCTAssertTrue(fingerprint.range(of: #"^[0-9a-f]{4}·[0-9a-f]{4}$"#, options: .regularExpression) != nil)
        XCTAssertFalse(element(app, "diagStartSessionButton").exists, "Con sesión no se ofrece crear otra")
        shot("13-diagnostico-sesion")

        // Persistencia: proceso nuevo, misma sesión restaurada del llavero.
        app.terminate()
        app = launch(diag)
        XCTAssertTrue(element(app, "diagSessionID").waitForExistence(timeout: 30))
        XCTAssertEqual(text(app, "diagAuth"), "Restaurada del llavero")
        XCTAssertEqual(text(app, "diagFingerprint"), fingerprint, "Misma sesión tras relanzar")

        // Servidor inaccesible: la sesión sigue en el llavero; Firestore sin respuesta. Reintentar.
        app.terminate()
        app = launch(offline.merging(["QSYM_DIAGNOSTICS": "1"]) { _, new in new })
        XCTAssertTrue(element(app, "diagFirestore").waitForExistence(timeout: 40))
        XCTAssertEqual(text(app, "diagFirestore"), "Sin respuesta del servidor")
        XCTAssertEqual(text(app, "diagFingerprint"), fingerprint, "La sesión no depende del servidor")
        element(app, "diagRetryButton").tap()
        XCTAssertTrue(element(app, "diagFirestore").waitForExistence(timeout: 40))
        shot("14-diagnostico-sin-servidor")
        app.terminate()

        // El diagnóstico nunca escribe en Firestore.
        let accountsAfter = try await Self.allAccountsCount()
        XCTAssertEqual(accountsAfter, accountsBefore, "El diagnóstico no crea asociaciones ni datos en Firestore")
        print("EVIDENCIA diagnóstico: sesión \(masked) · huella \(fingerprint) · asociaciones \(accountsBefore) → \(accountsAfter)")
    }

    // MARK: Prueba principal

    @MainActor
    func test01_IdentityPersistsAcrossRealRelaunches() async throws {
        let suffix = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6))
        let username = "ada_demo_\(suffix)"

        // 1. Primer arranque: bienvenida y creación.
        var app = launch(online)
        XCTAssertTrue(element(app, "createIdentityTitle").waitForExistence(timeout: 60), "Primer arranque: se espera la pantalla de creación")
        shot("01-bienvenida")

        let displayField = element(app, "displayNameField")
        typeReliably(displayField, "Ada Prueba")
        let usernameField = element(app, "usernameField")
        typeReliably(usernameField, username)
        shot("02-creacion-identidad")
        element(app, "createIdentityButton").tap()

        XCTAssertTrue(element(app, "profileQSymID").waitForExistence(timeout: 60))
        let qsymID = text(app, "profileQSymID")
        XCTAssertEqual(text(app, "profileUsername"), "@\(username)")
        shot("03-perfil")
        app.swipeUp()
        XCTAssertTrue(element(app, "profileQRCode").waitForExistence(timeout: 5))
        shot("04-codigo-qr")

        let rawID = qsymID.replacingOccurrences(of: "-", with: "")
        let before = try await Self.accounts(qsymId: rawID)
        XCTAssertEqual(before.count, 1, "Una sola asociación UID → QSym ID")
        let uid = try XCTUnwrap(before.first)
        let totalBefore = try await Self.allAccountsCount()

        // 2. Cierre y relanzamiento real (nuevo proceso).
        app.terminate()
        app = launch(online)
        XCTAssertTrue(element(app, "profileQSymID").waitForExistence(timeout: 60), "Tras relanzar se restaura la identidad")
        XCTAssertEqual(text(app, "profileQSymID"), qsymID)
        XCTAssertEqual(text(app, "profileUsername"), "@\(username)")
        XCTAssertFalse(element(app, "offlineBanner").exists)
        let afterRelaunch = try await Self.accounts(qsymId: rawID)
        let totalAfterRelaunch = try await Self.allAccountsCount()
        XCTAssertEqual(afterRelaunch, [uid], "Mismo Firebase UID asociado al mismo QSym ID")
        XCTAssertEqual(totalAfterRelaunch, totalBefore, "El relanzamiento no crea identidades")
        print("EVIDENCIA relanzamiento: QSym ID \(qsymID) · @\(username) · UID \(uid.prefix(6))… · asociaciones totales \(totalBefore) → \(totalAfterRelaunch)")
        shot("05-relanzada")

        // 3. Arranque sin conexión: nunca se ofrece crear otra identidad.
        app.terminate()
        app = launch(offline)
        var offlineOutcome = "ninguno"
        for _ in 0..<60 {
            if element(app, "profileQSymID").exists { offlineOutcome = "identidad en caché"; break }
            if element(app, "unresolvedScreen").exists { offlineOutcome = "estado sin resolver"; break }
            XCTAssertFalse(element(app, "createIdentityTitle").exists, "Sin conexión jamás debe ofrecerse crear una identidad")
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertNotEqual(offlineOutcome, "ninguno")
        XCTAssertFalse(element(app, "createIdentityTitle").exists)
        if offlineOutcome == "identidad en caché" {
            XCTAssertEqual(text(app, "profileQSymID"), qsymID)
            XCTAssertTrue(element(app, "offlineBanner").exists)
        }
        print("EVIDENCIA arranque sin conexión: \(offlineOutcome)")
        shot("06-sin-conexion")
        let totalOffline = try await Self.allAccountsCount()
        XCTAssertEqual(totalOffline, totalBefore)

        // 4. Vuelve la conexión: misma identidad, confirmada.
        app.terminate()
        app = launch(online)
        XCTAssertTrue(element(app, "profileQSymID").waitForExistence(timeout: 60))
        XCTAssertEqual(text(app, "profileQSymID"), qsymID)
        XCTAssertFalse(element(app, "offlineBanner").exists)
        let afterReconnect = try await Self.accounts(qsymId: rawID)
        XCTAssertEqual(afterReconnect, [uid])

        // 5. Búsqueda exacta.
        app.swipeUp()
        element(app, "openSearchButton").tap()
        let search = element(app, "searchField")
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        typeReliably(search, "@\(username)")
        element(app, "searchSubmitButton").tap()
        XCTAssertTrue(element(app, "searchResult").waitForExistence(timeout: 30))
        shot("07-busqueda")
        typeReliably(search, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        search.typeText("@nadie_\(suffix)")
        element(app, "searchSubmitButton").tap()
        XCTAssertTrue(element(app, "searchNotFound").waitForExistence(timeout: 30))
        shot("08-busqueda-sin-resultado")
        app.terminate()

        // 6. Estado sin resolver: sesión existente, sin caché disponible (otro proyecto) y sin red.
        var unresolvedEnv = offline
        unresolvedEnv["QSYM_FIREBASE_PROJECT_ID"] = "demo-qsym-sin-cache"
        app = launch(unresolvedEnv)
        var sawUnresolved = false
        for _ in 0..<60 {
            if element(app, "unresolvedScreen").exists { sawUnresolved = true; break }
            XCTAssertFalse(element(app, "createIdentityTitle").exists, "Con una sesión pendiente no se ofrece crear identidad")
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertTrue(sawUnresolved)
        shot("09-error-sin-resolver")
        app.terminate()

        // 7. Error de configuración: modo remoto sin GoogleService-Info.plist (la CI no lo tiene).
        app = launch(["QSYM_BACKEND": "remote"])
        XCTAssertTrue(element(app, "configurationErrorScreen").waitForExistence(timeout: 20))
        shot("10-error-configuracion")
        app.terminate()

        // 8. Icono oficial V2 en la pantalla de inicio.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons["QSym"]
        for _ in 0..<4 where !(icon.exists && icon.isHittable) {
            springboard.swipeLeft()
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertTrue(icon.exists && icon.isHittable, "El icono de QSym debe verse en la pantalla de inicio")
        shot("11-icono-v2")
    }

    // MARK: Verificación administrativa en el emulador (omite reglas con «Bearer owner»)

    private static func documents(_ collection: String) async throws -> [[String: Any]] {
        var all: [[String: Any]] = []
        var token: String?
        repeat {
            var components = URLComponents(string: "http://\(host):8080/v1/projects/demo-qsym/databases/(default)/documents/\(collection)")!
            components.queryItems = [URLQueryItem(name: "pageSize", value: "300")] + (token.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
            let (data, _) = try await URLSession.shared.data(for: request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            all += json["documents"] as? [[String: Any]] ?? []
            token = json["nextPageToken"] as? String
        } while token != nil
        return all
    }

    /// UID de las asociaciones `accounts/{uid}` que apuntan al QSym ID.
    private static func accounts(qsymId: String) async throws -> [String] {
        try await documents("accounts").compactMap { doc in
            let fields = doc["fields"] as? [String: [String: Any]]
            guard fields?["qsymId"]?["stringValue"] as? String == qsymId, let name = doc["name"] as? String else { return nil }
            return String(name.split(separator: "/").last ?? "")
        }
    }

    private static func allAccountsCount() async throws -> Int {
        try await documents("accounts").count
    }
}
