import Foundation

/// Lectura administrativa del emulador de Firestore (cabecera `Authorization: Bearer owner`,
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
