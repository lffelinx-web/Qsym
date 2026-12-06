import Foundation
import QSymCore

/// Borrador de mensaje validado antes de entregarse a un repositorio.
public struct MessageDraft: Hashable, Sendable {
    /// Longitud máxima provisional, en caracteres.
    public static let maximumLength = 4_096

    public let body: String

    /// Crea un borrador recortando espacios iniciales y finales.
    /// - Throws: `QSymError.invalidInput` si el texto está vacío o excede el máximo.
    public init(body rawBody: String) throws {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QSymError.invalidInput(reason: "El mensaje está vacío.")
        }
        guard trimmed.count <= Self.maximumLength else {
            throw QSymError.invalidInput(reason: "El mensaje supera \(Self.maximumLength) caracteres.")
        }
        self.body = trimmed
    }
}
