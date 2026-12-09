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
        // Incidencia de XCUITest (C4): en el primer arranque de un simulador recién creado, XCUITest puede
        // registrar «Failed to launch» aunque después la app arranque. Solo ese error se tolera (no
        // estricto) y queda registrado; las comprobaciones siguientes exigen la pantalla esperada.
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { $0.compactDescription.contains("Failed to launch") }
        XCTExpectFailure("Arranque de la app (XCUITest)", options: options) { app.launch() }
        if app.state != .runningForeground { print("EVIDENCIA XCUITest: arranque con incidencia; estado \(app.state.rawValue)") }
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
        // Primer arranque en frío del simulador (C4): la primera sonda puede agotar su tiempo antes de
        // que el emulador responda. Se reintenta UNA vez con el botón de la propia pantalla y se registra.
        if text(app, "diagFirestore") == "Sin respuesta del servidor" {
            print("EVIDENCIA diagnóstico: primera sonda sin respuesta en el arranque en frío; se reintenta una vez")
            element(app, "diagRetryButton").tap()
            let answered = NSPredicate(format: "label == %@ OR value == %@", "Servidor accesible · denegado por reglas", "Servidor accesible · denegado por reglas")
            let expectation = XCTNSPredicateExpectation(predicate: answered, object: element(app, "diagFirestore"))
            await fulfillment(of: [expectation], timeout: 40)
        }
        XCTAssertEqual(text(app, "diagFirestore"), "Servidor accesible · denegado por reglas",
                       "Las reglas operativas deniegan el sondeo: el servidor responde")

        if text(app, "diagAuth") == "Sin sesión" {
            XCTAssertFalse(element(app, "diagSessionID").exists)
            shot("12-diagnostico-sin-sesion")
            element(app, "diagStartSessionButton").tap()
            XCTAssertTrue(element(app, "diagSessionID").waitForExistence(timeout: 60))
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
        XCTAssertTrue(element(app, "diagSessionID").waitForExistence(timeout: 60))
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

    // MARK: Identidad (antes test01, dividida en C3 en cinco pruebas con la misma cobertura)

    /// Datos de la identidad creada en test01a que usan las siguientes (se ejecutan en orden alfabético
    /// en el mismo simulador).
    private struct CreatedIdentity: Codable {
        let qsymID: String
        let username: String
        let uid: String
        let totalAccounts: Int
        let suffix: String
    }

    /// Se guarda también en un archivo del runner: si XCTest reinicia el runner tras un tiempo agotado
    /// de XCUITest, las pruebas siguientes no pierden la identidad (antes fallaban en cadena).
    private static let createdFile = FileManager.default.temporaryDirectory.appendingPathComponent("qsym-uitest-created-identity.json")

    @MainActor private static var created: CreatedIdentity? {
        get { (try? Data(contentsOf: createdFile)).flatMap { try? JSONDecoder().decode(CreatedIdentity.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                try? data.write(to: createdFile, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: createdFile)
            }
        }
    }

    /// Cronómetro por fases: imprime cada fase al terminarla (si una prueba falla, quedan las anteriores).
    @MainActor
    private final class Laps {
        private let test: String
        private let start = ContinuousClock.now
        private var last = ContinuousClock.now
        init(_ test: String) { self.test = test }
        func lap(_ name: String) {
            let now = ContinuousClock.now
            print("EVIDENCIA \(test) tiempos · \(name): \(QSymUITests.ms(now - last)) (acumulado \(QSymUITests.ms(now - start)))")
            last = now
        }
    }

    @MainActor
    private func requireCreated() throws -> CreatedIdentity {
        try XCTUnwrap(Self.created, "Requiere la identidad creada en test01a")
    }

    /// Primera consulta tras un arranque (incidencia de XCUITest bajo vigilancia, C3 · incidencia 8 y C4).
    ///
    /// En runners lentos, la primera instantánea de accesibilidad tras lanzar la app puede agotar su
    /// tiempo («Failed to get matching snapshots»). **Solo** ese error de la infraestructura se tolera
    /// (no estricto) y queda registrado como EVIDENCIA; después se vuelve a exigir que el elemento
    /// aparezca. Cualquier otro fallo sigue siendo un fallo.
    @MainActor
    private func appearsAfterLaunch(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 60) -> Bool {
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { $0.compactDescription.contains("Failed to get matching snapshots") }
        var slow = false
        XCTExpectFailure("Instantánea de accesibilidad agotada (XCUITest)", options: options) {
            let start = ContinuousClock.now
            if !element(app, id).waitForExistence(timeout: timeout) { slow = true }
            if ContinuousClock.now - start > .seconds(25) { slow = true }
        }
        if slow { print("EVIDENCIA XCUITest: primera consulta tras el arranque larga o agotada ((id)); se comprueba de nuevo") }
        return element(app, id).waitForExistence(timeout: timeout)
    }

    /// Arranque en línea hasta el perfil de la identidad existente.
    @MainActor
    private func launchToProfile(_ identity: CreatedIdentity) -> XCUIApplication {
        let app = launch(online)
        XCTAssertTrue(appearsAfterLaunch(app, "profileQSymID"), "El perfil aparece tras relanzar")
        XCTAssertEqual(text(app, "profileQSymID"), identity.qsymID)
        return app
    }

    @MainActor
    func test01a_CreateIdentityAndRelaunch() async throws {
        Self.created = nil // nunca se reutiliza una identidad de otra ejecución
        let laps = Laps("test01a")
        let suffix = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6))
        let username = "ada_demo_\(suffix)"

        // 1. Primer arranque: bienvenida y creación.
        var app = launch(online)
        XCTAssertTrue(appearsAfterLaunch(app, "createIdentityTitle"), "Primer arranque: se espera la pantalla de creación")
        shot("01-bienvenida")
        laps.lap("1a primer arranque hasta la pantalla de creación")

        typeReliably(element(app, "displayNameField"), "Ada Prueba")
        typeReliably(element(app, "usernameField"), username)
        shot("02-creacion-identidad")
        laps.lap("1b escritura del formulario")
        element(app, "createIdentityButton").tap()

        XCTAssertTrue(element(app, "profileQSymID").waitForExistence(timeout: 60))
        laps.lap("1c creación de la identidad hasta el perfil")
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
        laps.lap("1d código QR y verificación administrativa")
        // Identidad creada y verificada: las pruebas siguientes ya pueden usarla aunque falle el relanzamiento.
        Self.created = CreatedIdentity(qsymID: qsymID, username: username, uid: uid, totalAccounts: totalBefore, suffix: suffix)

        // 2. Cierre y relanzamiento real (nuevo proceso).
        app.terminate()
        app = launch(online)
        XCTAssertTrue(appearsAfterLaunch(app, "profileQSymID"), "Tras relanzar se restaura la identidad")
        XCTAssertEqual(text(app, "profileQSymID"), qsymID)
        XCTAssertEqual(text(app, "profileUsername"), "@\(username)")
        XCTAssertFalse(element(app, "offlineBanner").exists)
        let afterRelaunch = try await Self.accounts(qsymId: rawID)
        let totalAfterRelaunch = try await Self.allAccountsCount()
        XCTAssertEqual(afterRelaunch, [uid], "Mismo Firebase UID asociado al mismo QSym ID")
        XCTAssertEqual(totalAfterRelaunch, totalBefore, "El relanzamiento no crea identidades")
        print("EVIDENCIA relanzamiento: QSym ID \(qsymID) · @\(username) · UID \(uid.prefix(6))… · asociaciones totales \(totalBefore) → \(totalAfterRelaunch)")
        shot("05-relanzada")
        laps.lap("2 cierre y relanzamiento con restauración")
        app.terminate()
        Self.created = CreatedIdentity(qsymID: qsymID, username: username, uid: uid, totalAccounts: totalBefore, suffix: suffix)
    }

    @MainActor
    func test01b_OfflineLaunchKeepsIdentityAndReconnects() async throws {
        let identity = try requireCreated()
        let laps = Laps("test01b")
        let rawID = identity.qsymID.replacingOccurrences(of: "-", with: "")

        // 3. Arranque sin conexión: nunca se ofrece crear otra identidad.
        var app = launch(offline)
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
            XCTAssertEqual(text(app, "profileQSymID"), identity.qsymID)
            XCTAssertTrue(element(app, "offlineBanner").exists)
        }
        print("EVIDENCIA arranque sin conexión: \(offlineOutcome)")
        shot("06-sin-conexion")
        laps.lap("3 arranque sin conexión (\(offlineOutcome))")
        let totalOffline = try await Self.allAccountsCount()
        XCTAssertEqual(totalOffline, identity.totalAccounts)

        // 4. Vuelve la conexión: misma identidad, confirmada.
        app.terminate()
        app = launchToProfile(identity)
        XCTAssertFalse(element(app, "offlineBanner").exists)
        let afterReconnect = try await Self.accounts(qsymId: rawID)
        XCTAssertEqual(afterReconnect, [identity.uid])
        laps.lap("4 vuelta de la conexión")
        app.terminate()
    }

    @MainActor
    func test01c_ExactSearch() async throws {
        let identity = try requireCreated()
        let laps = Laps("test01c")
        let app = launchToProfile(identity)
        laps.lap("arranque hasta el perfil")

        // 5. Búsqueda exacta y sin resultado.
        app.swipeUp()
        element(app, "openSearchButton").tap()
        let search = element(app, "searchField")
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        typeReliably(search, "@\(identity.username)")
        element(app, "searchSubmitButton").tap()
        XCTAssertTrue(element(app, "searchResult").waitForExistence(timeout: 30))
        shot("07-busqueda")
        laps.lap("5a búsqueda exacta")
        typeReliably(search, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        search.typeText("@nadie_\(identity.suffix)")
        element(app, "searchSubmitButton").tap()
        XCTAssertTrue(element(app, "searchNotFound").waitForExistence(timeout: 30))
        shot("08-busqueda-sin-resultado")
        laps.lap("5b búsqueda sin resultado")
        app.terminate()
    }

    @MainActor
    func test01d_UnresolvedAndConfigurationErrors() async throws {
        _ = try requireCreated()
        let laps = Laps("test01d")

        // 6. Estado sin resolver: sesión existente, sin caché disponible (otro proyecto) y sin red.
        var unresolvedEnv = offline
        unresolvedEnv["QSYM_FIREBASE_PROJECT_ID"] = "demo-qsym-sin-cache"
        var app = launch(unresolvedEnv)
        var sawUnresolved = false
        for _ in 0..<60 {
            if element(app, "unresolvedScreen").exists { sawUnresolved = true; break }
            XCTAssertFalse(element(app, "createIdentityTitle").exists, "Con una sesión pendiente no se ofrece crear identidad")
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertTrue(sawUnresolved)
        shot("09-error-sin-resolver")
        app.terminate()
        laps.lap("6 estado sin resolver")

        // 7. Error de configuración: modo remoto sin GoogleService-Info.plist (la CI no lo tiene).
        app = launch(["QSYM_BACKEND": "remote"])
        XCTAssertTrue(element(app, "configurationErrorScreen").waitForExistence(timeout: 20))
        shot("10-error-configuracion")
        app.terminate()
        laps.lap("7 error de configuración")
    }

    @MainActor
    func test01e_HomeScreenIcon() async throws {
        let laps = Laps("test01e")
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
        laps.lap("8 icono en la pantalla de inicio")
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
        XCTAssertTrue(appearsAfterLaunch(app, "profileQSymID"))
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

    // MARK: C3 — historial sin red y pendientes que sobreviven al relanzamiento

    /// Abre la conversación con una identidad sembrada desde la búsqueda.
    @MainActor
    private func openConversation(_ app: XCUIApplication, username: String) {
        app.swipeUp()
        element(app, "openSearchButton").tap()
        let search = element(app, "searchField")
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        typeReliably(search, "@\(username)")
        element(app, "searchSubmitButton").tap()
        XCTAssertTrue(element(app, "sendMessageButton").waitForExistence(timeout: 30))
        element(app, "sendMessageButton").tap()
        XCTAssertTrue(element(app, "messageField").waitForExistence(timeout: 30))
    }

    /// Desde el perfil: «Conversaciones» → la única fila.
    @MainActor
    private func openFromList(_ app: XCUIApplication) {
        app.swipeUp()
        let button = element(app, "openConversationsButton")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let row = element(app, "conversationRow")
        XCTAssertTrue(row.waitForExistence(timeout: 30), "La lista muestra la conversación")
        row.tap()
        XCTAssertTrue(element(app, "messageField").waitForExistence(timeout: 30))
    }

    @MainActor
    private func messageCount(_ cid: String, body: String) async throws -> Int {
        try await Self.documents("conversations/\(cid)/messages").filter {
            (($0["fields"] as? [String: [String: Any]])?["body"]?["stringValue"] as? String) == body
        }.count
    }

    @MainActor
    func test03_OfflineHistoryAndPendingSurviveRelaunch() async throws {
        let laps = Laps("test03")
        let suffix = String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6))

        // 1. En línea: conversación con una identidad sembrada, un mensaje enviado y una respuesta.
        var app = launch(online)
        let profileID = element(app, "profileQSymID"), create = element(app, "createIdentityTitle")
        for _ in 0..<60 where !profileID.exists && !create.exists { try await Task.sleep(for: .seconds(1)) }
        if create.exists {
            typeReliably(element(app, "displayNameField"), "Eva Prueba")
            typeReliably(element(app, "usernameField"), "eva_demo_\(suffix)")
            element(app, "createIdentityButton").tap()
        }
        XCTAssertTrue(appearsAfterLaunch(app, "profileQSymID"))
        let myID = text(app, "profileQSymID").replacingOccurrences(of: "-", with: "")
        let neoUsername = "neo_demo_\(suffix)"
        let neoID = try await Self.seedIdentity(username: neoUsername, displayName: "Neo Prueba")
        let cid = "dm1_" + [myID, neoID].sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.joined(separator: "_")
        openConversation(app, username: neoUsername)
        typeReliably(element(app, "messageField"), "Mensaje con conexión")
        element(app, "messageSendButton").tap()
        XCTAssertTrue(element(app, "messageStatusSent").waitForExistence(timeout: 30))
        let reply = "Respuesta guardada para leer sin red"
        try await Self.seedMessage(cid: cid, sender: neoID, body: reply)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", reply)).firstMatch.waitForExistence(timeout: 15))
        // Se visita la lista en línea para que también esté disponible sin red.
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element(app, "profileQSymID").waitForExistence(timeout: 10))
        openFromList(app)
        app.terminate()
        laps.lap("1 conversación en línea con historial")

        // 2. Sin conexión: el historial se lee de la caché propia y el nuevo mensaje queda pendiente.
        app = launch(offline)
        XCTAssertTrue(appearsAfterLaunch(app, "profileQSymID"), "Sin conexión, la identidad se restaura desde la caché")
        let offlineApp = app
        openFromList(offlineApp)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", reply)).firstMatch.waitForExistence(timeout: 15), "Historial sin internet")
        shot("15-historial-sin-conexion")
        let pendingText = "Escrito sin conexión"
        typeReliably(element(app, "messageField"), pendingText)
        element(app, "messageSendButton").tap()
        XCTAssertTrue(element(app, "messageStatusPending").waitForExistence(timeout: 10), "Guardado y visible como pendiente")
        shot("16-pendiente-sin-conexion")
        let whileOffline = try await messageCount(cid, body: pendingText)
        XCTAssertEqual(whileOffline, 0, "Sin conexión no llega al servidor")
        app.terminate() // cierre con un pendiente
        laps.lap("2 sin conexión: historial y pendiente")

        // 3. Relanzamiento en línea: el pendiente se envía solo, una vez, sin abrir la conversación.
        let relaunchStart = ContinuousClock.now
        app = launch(online)
        XCTAssertTrue(appearsAfterLaunch(app, "profileQSymID"))
        var delivered = 0
        for _ in 0..<60 where delivered == 0 {
            try await Task.sleep(for: .seconds(1))
            delivered = try await messageCount(cid, body: pendingText)
        }
        XCTAssertEqual(delivered, 1, "El pendiente se envía tras relanzar, exactamente una vez")
        print("EVIDENCIA test03 recuperación tras relanzar: pendiente entregado en \(Self.ms(ContinuousClock.now - relaunchStart)) desde el arranque")
        openFromList(app)
        let pendingBubble = app.staticTexts.matching(NSPredicate(format: "label == %@", pendingText)).firstMatch
        XCTAssertTrue(pendingBubble.waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, "messageStatusSent").waitForExistence(timeout: 15))
        XCTAssertFalse(element(app, "messageStatusPending").exists, "Ya no queda nada pendiente")
        shot("17-enviado-tras-relanzar")
        let total = try await Self.documents("conversations/\(cid)/messages").count
        XCTAssertEqual(total, 3, "Enviado, respuesta y el pendiente: sin duplicados")
        laps.lap("3 relanzamiento en línea y entrega")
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
