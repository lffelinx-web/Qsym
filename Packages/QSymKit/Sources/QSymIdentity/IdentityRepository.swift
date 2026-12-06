/// Contrato del almacén de identidades. Las implementaciones (local, Firebase)
/// viven en QSymInfrastructure; Features solo conoce este protocolo.
public protocol IdentityRepository: Sendable {
    /// Restaura la sesión existente sin crear nada.
    /// - Throws: `IdentityError.temporarilyUnavailable` si el estado no puede resolverse.
    func restoreSession() async throws(IdentityError) -> SessionRestoration

    /// Crea la identidad de forma atómica: reserva del nombre de usuario, perfil
    /// público y asociación privada con la sesión de autenticación.
    /// Inicia una sesión anónima solo si no existe ninguna.
    func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile

    /// Búsqueda exacta. Devuelve `nil` si no existe.
    func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile?
}
