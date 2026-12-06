import Foundation
import Testing
import QSymCore
@testable import QSymIdentity

@Suite("Identity")
struct IdentityTests {
    @Test("signedOut no tiene sesión")
    func signedOut() {
        #expect(AuthenticationState.signedOut.isSignedIn == false)
        #expect(AuthenticationState.signedOut.session == nil)
    }

    @Test("signedIn expone la sesión")
    func signedIn() {
        let session = IdentitySession(
            user: UserProfile(id: UserID("u1"), displayName: "Ada"),
            startedAt: Date(timeIntervalSince1970: 0)
        )
        let state = AuthenticationState.signedIn(session)
        #expect(state.isSignedIn)
        #expect(state.session?.user.displayName == "Ada")
    }
}
