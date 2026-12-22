import AuthenticationServices
import CrossplayCore
import Foundation
import Observation

/// The one owner of Spotify Web API sign-in state. It holds the client ID, runs the sign-in, and
/// builds a fresh `SpotifyAuthorizer` and `SpotifyWebAPI` for each sign-in, dropping them on sign-out
/// or when the client ID changes so a stale session never writes to the keychain.
@MainActor @Observable
final class SpotifyAccount {
    enum State: Equatable {
        case noClientID, signedOut, signingIn, signedIn
        case error(String)
    }

    static let clientIDKey = "spotifyClientID"

    private(set) var state: State = .noClientID
    /// Client IDs whose API quota ran out. It survives sign-out and sign-in until Crossplay restarts.
    private var quotaClientIDs: Set<String> = []
    private(set) var clientID: String
    var quotaExceeded: Bool { quotaClientIDs.contains(clientID) }
    /// Non-nil only while signed in.
    private(set) var api: SpotifyWebAPI?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: SpotifyTokenStore
    @ObservationIgnored private let webAuth = SpotifyWebAuth()
    @ObservationIgnored private var session: (authorizer: SpotifyAuthorizer, generation: UUID)?
    /// The sign-out of the last dropped session, so a new sign-in starts after it has finished.
    @ObservationIgnored private var dropping: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, store: SpotifyTokenStore = KeychainTokenStore()) {
        self.defaults = defaults
        self.store = store
        clientID = (defaults.string(forKey: Self.clientIDKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { return }
        if (try? store.load()) != nil {
            openSession()
            state = .signedIn
        } else {
            state = .signedOut
        }
    }

    // MARK: Commands

    /// Saves the client ID, trimmed. A different one signs out, since the tokens belong to the old app.
    func setClientID(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != clientID else { return }
        dropSession()
        clientID = trimmed
        defaults.set(trimmed, forKey: Self.clientIDKey)
        state = trimmed.isEmpty ? .noClientID : .signedOut
    }

    func signIn() async {
        guard state != .signingIn, !clientID.isEmpty else { return }
        state = .signingIn
        dropSession()
        await dropping?.value
        let authorizer = makeSession()
        let generation = authorizer.generation
        let request = SpotifyPKCE.authorizeRequest(clientID: clientID)
        do {
            let callback = try await webAuth.run(url: request.url)
            let code = try SpotifyPKCE.code(from: callback, expectedState: request.state)
            try await authorizer.exchange(code: code, verifier: request.verifier)
            guard session?.generation == generation else { return }
            api = makeAPI(for: authorizer)
            state = .signedIn
        } catch {
            guard session?.generation == generation else { return }
            dropSession()
            state = Self.state(after: error)
            DiagnosticsLog.log("spotify sign-in: \(state)")
        }
    }

    func signOut() {
        dropSession()
        state = clientID.isEmpty ? .noClientID : .signedOut
    }

    // MARK: Session

    private func openSession() {
        api = makeAPI(for: makeSession())
    }

    private func makeSession() -> SpotifyAuthorizer {
        let generation = UUID()
        let authorizer = SpotifyAuthorizer(
            clientID: clientID, store: store, generation: generation,
            onStatus: statusHandler(generation), log: { DiagnosticsLog.log($0) })
        session = (authorizer, generation)
        return authorizer
    }

    private func makeAPI(for authorizer: SpotifyAuthorizer) -> SpotifyWebAPI {
        SpotifyWebAPI(
            authorizer: authorizer, onStatus: statusHandler(authorizer.generation),
            quotaExceeded: quotaExceeded)
    }

    /// Clears the tokens and retires the current authorizer. Its late saves and reports are ignored.
    private func dropSession() {
        api = nil
        webAuth.cancel()
        guard let old = session?.authorizer else { return }
        session = nil
        let previous = dropping
        dropping = Task {
            await previous?.value
            await old.signOut()
        }
    }

    private func statusHandler(_ generation: UUID) -> @Sendable (SpotifyAPIStatus) -> Void {
        { [weak self] status in
            Task { @MainActor in self?.apply(status, generation: generation) }
        }
    }

    private func apply(_ status: SpotifyAPIStatus, generation: UUID) {
        guard session?.generation == generation else { return }
        switch status {
        case .ok:
            break
        case .quotaExceeded:
            quotaClientIDs.insert(clientID)
        case .signedOut:
            dropSession()
            state = .error("Your Spotify sign-in expired. Sign in again.")
        }
    }

    private static func state(after error: Error) -> State {
        switch error {
        case let error as ASWebAuthenticationSessionError where error.code == .canceledLogin:
            .signedOut
        case SpotifyWebAuth.Failure.couldNotStart:
            .error("Could not open the sign-in window")
        case SpotifyAuthError.denied:
            .error("Spotify sign-in was not allowed")
        case SpotifyAuthError.stateMismatch, SpotifyAuthError.missingCode:
            .error("Spotify sign-in did not complete. Try again.")
        case let error as SpotifyAPIError:
            .error("Spotify sign-in failed: \(error)")
        default:
            .error("Spotify sign-in failed")
        }
    }
}
