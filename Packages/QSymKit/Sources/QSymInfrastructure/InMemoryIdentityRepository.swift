import Foundation
import QSymCore
import QSymIdentity

/// Implementación local en memoria de `IdentityRepository`, con la misma semántica
/// que la de Firebase: unicidad del nombre de usuario, una identidad por sesión y
/// QSym ID aleatorio con comprobación de colisiones. No persiste ni usa red.
public actor InMemoryIdentityRepository: IdentityRepository {
    private var sessionHasAuth = false
    private var ownQSymID: QSymID?
    private var profiles: [QSymID: IdentityProfile] = [:]
    private var usernames: [Username: QSymID] = [:]
    private let generator: QSymIDGenerator
    private let now: @Sendable () -> Date

    public init(
        generator: QSymIDGenerator = QSymIDGenerator(),
        seed: [IdentityProfile] = [],
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.generator = generator
        self.now = now
        for profile in seed {
            profiles[profile.qsymID] = profile
            usernames[profile.username] = profile.qsymID
        }
    }

    public func restoreSession() async throws(IdentityError) -> SessionRestoration {
        guard sessionHasAuth else { return .noSession }
        guard let id = ownQSymID else { return .authenticatedWithoutIdentity }
        guard let profile = profiles[id] else { throw .incompleteRecord }
        return .identity(profile)
    }

    public func createIdentity(username: Username, displayName: DisplayName) async throws(IdentityError) -> IdentityProfile {
        guard ownQSymID == nil else { throw .alreadyHasIdentity }
        guard usernames[username] == nil else { throw .usernameTaken }
        let id = try uniqueID()
        let profile = IdentityProfile(qsymID: id, username: username, displayName: displayName, createdAt: now())
        sessionHasAuth = true
        profiles[id] = profile
        usernames[username] = id
        ownQSymID = id
        return profile
    }

    public func lookup(_ query: IdentityLookup) async throws(IdentityError) -> IdentityProfile? {
        switch query {
        case .qsymID(let id): profiles[id]
        case .username(let name): usernames[name].flatMap { profiles[$0] }
        }
    }

    private func uniqueID() throws(IdentityError) -> QSymID {
        for _ in 0..<FirestoreIdentitySchema.maxIDAttempts {
            let candidate: QSymID
            do { candidate = try generator.next() } catch { throw .randomGenerationFailed }
            if profiles[candidate] == nil { return candidate }
        }
        throw .idCollisionExhausted
    }
}
