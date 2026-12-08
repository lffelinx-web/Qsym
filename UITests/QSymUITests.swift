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
        // Instrumentación (C2): tiempo de cada fase, impreso al terminarla, para localizar dónde se
        // concentra la duración de esta prueba (109–189 s en CI). Si falla, quedan las fases completadas.
        let testStart = ContinuousClock.now
        var lapStart = testStart
        func lap(_ name: String) {
            let now = ContinuousClock.now
            print("EVIDENCIA test01 tiempos · \(name): \(Self.ms(now - lapStart)) (acumulado \(Self.ms(now - testStart)))")
            lapStart = now
        }

        let suffix = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6))
        let username = "ada_demo_\(suffix)"

        // 1. Primer arranque: bienvenida y creación.
        var app = launch(online)
        XCTAssertTrue(element(app, "createIdentityTitle").waitForExistence(timeout: 60), "Primer arranque: se espera la pantalla de creación")
        shot("01-bienvenida")
        lap("1a primer arranque hasta la pantalla de creación")

        let displayField = element(app, "displayNameField")
        typeReliably(displayField, "Ada Prueba")
        let usernameField = element(app, "usernameField")
        typeReliably(usernameField, username)
        shot("02-creacion-identidad")
        lap("1b escritura del formulario")
        element(app, "createIdentityButton").tap()

        XCTAssertTrue(element(app, "profileQSymID").waitForExistence(timeout: 60))
        lap("1c creación de la identidad hasta el perfil")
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
        lap("1d código QR y verificación administrativa")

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
        lap("2 cierre y relanzamiento con restauración")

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
        lap("3 arranque sin conexión (\(offlineOutcome))")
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
        lap("4 vuelta de la conexión")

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
        lap("5 búsqueda exacta y sin resultado")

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
        lap("6 estado sin resolver")

        // 7. Error de configuración: modo remoto sin GoogleService-Info.plist (la CI no lo tiene).
        app = launch(["QSYM_BACKEND": "remote"])
        XCTAssertTrue(element(app, "configurationErrorScreen").waitForExistence(timeout: 20))
        shot("10-error-configuracion")
        app.terminate()
        lap("7 error de configuración")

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
        lap("8 icono en la pantalla de inicio")
    }

    // MARK: C2 — conversación: enviar y recibir en tiempo real

    /// Se ejecuta después de test01 (orden alfabético). La otra identidad («Leo Prueba») y su
    /// respuesta las siembra el administrador del emulador: son ficticias y no pasan por la app.
    @MainActor
    func test02_ConversationSendAndReceive() async throws {
        let suffix = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6))

        // 1. Identidad propia: la de test01 si sigue en el simulador; si no, se crea una.
        let app = launch(online)
        let profileID = element(app, "profileQSymID"), create = element(app, "createIdentityTitle")
        for _ in 0..<60 where !profileID.exists && !create.exists { try await Task.sleep(for: .seconds(1)) }
        if create.exists {
            typeReliably(element(app, "displayNameField"), "Eva Prueba")
            typeReliably(element(app, "usernameField"), "eva_demo_\(suffix)")
            element(app, "createIdentityButton").tap()
        }
        XCTAssertTrue(profileID.waitForExistence(timeout: 60))
        let myID = text(app, "profileQSymID").replacingOccurrences(of: "-", with: "")
        XCTAssertEqual(myID.count, 16)

        // 2. Otra identidad ficticia, sembrada en el emulador.
        let leoUsername = "leo_demo_\(suffix)"
        let leoID = try await Self.seedIdentity(username: leoUsername, displayName: "Leo Prueba")
        let cid = "dm1_" + [myID, leoID].sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.joined(separator: "_")

        // 3. Búsqueda → «Enviar mensaje» → conversación abierta.
        app.swipeUp()
        element(app, "openSearchButton").tap()
        let search = element(app, "searchField")
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        typeReliably(search, "@\(leoUsername)")
        element(app, "searchSubmitButton").tap()
        XCTAssertTrue(element(app, "sendMessageButton").waitForExistence(timeout: 30))
        element(app, "sendMessageButton").tap()
        XCTAssertTrue(element(app, "messageField").waitForExistence(timeout: 30), "La conversación se abre con el campo de escritura")
        shot("12-conversacion-vacia")

        // 4. Enviar: «Enviando…» y después «Enviado» (solo con la hora del servidor).
        let sentText = "Hola Leo, mensaje de prueba ✅"
        let sendStart = ContinuousClock.now
        typeReliably(element(app, "messageField"), sentText)
        element(app, "messageSendButton").tap()
        XCTAssertTrue(element(app, "messageStatusSent").waitForExistence(timeout: 30), "El mensaje pasa a «Enviado»")
        print("EVIDENCIA test02 envío: escritura y confirmación en la interfaz \(Self.ms(ContinuousClock.now - sendStart))")
        shot("13-mensaje-enviado")

        let stored = try await Self.documents("conversations/\(cid)/messages")
        XCTAssertEqual(stored.count, 1, "Un solo documento por mensaje")
        let fields = stored.first?["fields"] as? [String: [String: Any]]
        XCTAssertEqual(fields?["senderId"]?["stringValue"] as? String, myID)
        XCTAssertEqual((fields?["body"]?["stringValue"] as? String).map { Array($0.utf8) }, Array(sentText.utf8), "Bytes UTF-8 exactos")

        // 5. Recibir en tiempo real: la otra identidad responde (escritura administrativa).
        let replyText = "Hola Eva, respuesta ficticia de Leo"
        let replyStart = ContinuousClock.now
        try await Self.seedMessage(cid: cid, sender: leoID, body: replyText)
        let reply = app.staticTexts.matching(NSPredicate(format: "label == %@", replyText)).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 15), "La respuesta aparece sin recargar")
        print("EVIDENCIA test02 recepción en la interfaz: \(Self.ms(ContinuousClock.now - replyStart))")
        XCTAssertTrue(element(app, "messageReceived").exists)
        shot("14-mensaje-recibido")

        // 6. Texto vacío: no se envía nada.
        element(app, "messageSendButton").tap()
        XCTAssertTrue(element(app, "composeError").waitForExistence(timeout: 5))
        let finalCount = try await Self.documents("conversations/\(cid)/messages").count
        XCTAssertEqual(finalCount, 2, "El texto vacío no crea documentos")
        app.terminate()
    }

    // MARK: Verificación administrativa en el emulador (omite reglas con «Bearer owner»)

    static func ms(_ duration: Duration) -> String {
        let ms = Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
        return String(format: "%.0f ms", ms)
    }

    private static func commit(_ writes: [[String: Any]]) async throws {
        var request = URLRequest(url: URL(string: "http://\(host):8080/v1/projects/demo-qsym/databases/(default)/documents:commit")!)
        request.httpMethod = "POST"
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["writes": writes])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw NSError(domain: "QSymUITests", code: status, userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
        }
    }

    private static func create(_ path: String, _ fields: [String: String], serverTime: [String]) -> [String: Any] {
        [
            "update": [
                "name": "projects/demo-qsym/databases/(default)/documents/\(path)",
                "fields": fields.mapValues { ["stringValue": $0] },
            ],
            "updateTransforms": serverTime.map { ["fieldPath": $0, "setToServerValue": "REQUEST_TIME"] },
            "currentDocument": ["exists": false],
        ]
    }

    private static func randomCrockford(_ count: Int) -> String {
        String((0..<count).map { _ in "0123456789ABCDEFGHJKMNPQRSTVWXYZ".randomElement()! })
    }

    /// Identidad ficticia completa (asociación, perfil y reserva), como la crearía la app.
    private static func seedIdentity(username: String, displayName: String) async throws -> String {
        let qsymID = randomCrockford(16)
        let uid = "uitest\(randomCrockford(10).lowercased())"
        try await commit([
            create("accounts/\(uid)", ["qsymId": qsymID], serverTime: ["createdAt"]),
            create("profiles/\(qsymID)", ["qsymId": qsymID, "username": username, "displayName": displayName], serverTime: ["createdAt"]),
            create("usernames/\(username)", ["qsymId": qsymID], serverTime: []),
        ])
        return qsymID
    }

    /// Mensaje de la otra identidad con `createdAt` = hora del servidor.
    private static func seedMessage(cid: String, sender: String, body: String) async throws {
        let id = "0" + randomCrockford(25)
        var write = create("conversations/\(cid)/messages/\(id)", ["senderId": sender, "body": body], serverTime: ["createdAt"])
        var update = write["update"] as! [String: Any]
        var fields = update["fields"] as! [String: Any]
        fields["clientCreatedAt"] = ["timestampValue": ISO8601DateFormatter().string(from: Date())]
        update["fields"] = fields
        write["update"] = update
        try await commit([write])
    }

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
