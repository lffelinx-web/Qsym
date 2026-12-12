import Foundation

/// Lectura (y, solo para la prueba de I-8 de la lista, escritura) administrativa del emulador de Firestore (cabecera `Authorization: Bearer owner`,
/// que el emulador acepta para omitir las reglas). Solo para verificar invariantes en pruebas:
/// número real de asociaciones, perfiles y reservas. No existe nada equivalente en remoto.
enum EmulatorAdmin {
    struct Document {
        let id: String
        let fields: [String: String]
    }

    static var base: String {
        let host = ProcessInfo.processInfo.environment["QSYM_EMULATOR_HOST"] ?? "127.0.0.1"
        return "http://\(host):8080/v1/projects/demo-qsym/databases/(default)/documents"
    }

    static func documents(_ collection: String) async throws -> [Document] {
        var result: [Document] = []
        var pageToken: String?
        repeat {
            var components = URLComponents(string: "\(base)/\(collection)")!
            components.queryItems = [URLQueryItem(name: "pageSize", value: "300")] + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
            let (data, _) = try await URLSession.shared.data(for: request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            for doc in json["documents"] as? [[String: Any]] ?? [] {
                let name = doc["name"] as? String ?? ""
                let fields = (doc["fields"] as? [String: [String: Any]] ?? [:]).compactMapValues { $0["stringValue"] as? String }
                result.append(Document(id: String(name.split(separator: "/").last ?? ""), fields: fields))
            }
            pageToken = json["nextPageToken"] as? String
        } while pageToken != nil
        return result
    }

    /// Escritura administrativa de una conversación (solo pruebas, I-8 en `conversations(of:)`): omite las
    /// reglas para crear muchas conversaciones de una identidad ficticia sin crear una identidad por cada
    /// interlocutor. Los campos siguen exactamente `FirestoreConversationSchema`. Con `onlyCreatedAt`, solo
    /// se actualiza `createdAt`, lo que cambia el orden de la lista y genera una instantánea nueva.
    static func writeConversation(id: String, members: [String], createdBy: String, createdAt: Date, onlyCreatedAt: Bool = false) async throws {
        var components = URLComponents(string: "\(base)/conversations/\(id)")!
        if onlyCreatedAt { components.queryItems = [URLQueryItem(name: "updateMask.fieldPaths", value: "createdAt")] }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "PATCH"
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var fields: [String: Any] = ["createdAt": ["timestampValue": formatter.string(from: createdAt)]]
        if !onlyCreatedAt {
            fields["members"] = ["arrayValue": ["values": members.map { ["stringValue": $0] }]]
            fields["createdBy"] = ["stringValue": createdBy]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    }

    /// Invariante de unicidad para una identidad: exactamente una asociación, un perfil y una reserva.
    static func counts(qsymId: String, username: String) async throws -> (accounts: Int, profilesWithUsername: Int, reservations: Int) {
        async let accounts = documents("accounts")
        async let profiles = documents("profiles")
        async let usernames = documents("usernames")
        return (
            try await accounts.filter { $0.fields["qsymId"] == qsymId }.count,
            try await profiles.filter { $0.fields["username"] == username }.count,
            try await usernames.filter { $0.id == username }.count
        )
    }
}
