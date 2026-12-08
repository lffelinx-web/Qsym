import Observation
import QSymIdentity

/// Búsqueda exacta por nombre de usuario o QSym ID.
@MainActor
@Observable
public final class IdentitySearchViewModel {
    public enum Outcome: Equatable {
        case idle
        case searching
        case found(IdentityProfile)
        case notFound
        case invalid(String)
        case failed(String)
    }

    public var query = ""
    public private(set) var outcome: Outcome = .idle
    private let repository: any IdentityRepository

    public init(repository: any IdentityRepository) {
        self.repository = repository
    }

    public func search() async {
        let lookup: IdentityLookup
        do {
            lookup = try IdentityLookup.parse(query)
        } catch {
            outcome = .invalid(error.errorDescription ?? "Búsqueda no válida.")
            return
        }
        outcome = .searching
        do {
            if let profile = try await repository.lookup(lookup) {
                outcome = .found(profile)
            } else {
                outcome = .notFound
            }
        } catch {
            outcome = .failed(error.errorDescription ?? "No se pudo completar la búsqueda.")
        }
    }
}
