import Foundation

/// Holds one sign-in: exchanges the authorization code, keeps the tokens fresh and saves them.
///
/// An authorizer belongs to one sign-in session. `invalidate` retires it: it then neither saves, clears
/// nor reports, so a stale refresh finishing late cannot touch a newer sign-in's tokens.
public actor SpotifyAuthorizer {
    private static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!
    /// A token this close to expiry is refreshed first.
    private static let refreshMargin: TimeInterval = 60

    public nonisolated let generation: UUID
    private let clientID: String
    private let store: SpotifyTokenStore
    private let session: URLSession
    private let now: @Sendable () -> Date
    private let onStatus: @Sendable (SpotifyAPIStatus) -> Void
    private let log: @Sendable (String) -> Void
    private var tokens: SpotifyTokens?
    private var invalidated = false
    /// The refresh in flight. Only the task itself clears it, and only while it is still the current one.
    private var refreshing: (id: UUID, task: Task<Result<SpotifyTokens, SpotifyAPIError>, Never>)?

    public init(
        clientID: String, store: SpotifyTokenStore, session: URLSession = .shared,
        generation: UUID = UUID(), now: @escaping @Sendable () -> Date = { Date() },
        onStatus: @escaping @Sendable (SpotifyAPIStatus) -> Void = { _ in },
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.clientID = clientID
        self.store = store
        self.session = session
        self.generation = generation
        self.now = now
        self.onStatus = onStatus
        self.log = log
        do {
            tokens = try store.load()
        } catch {
            log("spotify: could not read the saved sign-in: \(error)")
            tokens = nil
        }
    }

    public var isSignedIn: Bool { tokens != nil }

    /// Stops this authorizer from saving, clearing or reporting.
    public func invalidate() {
        invalidated = true
    }

    /// Forgets the tokens and retires the authorizer.
    public func signOut() {
        tokens = nil
        refreshing?.task.cancel()
        refreshing = nil
        if !invalidated {
            do { try store.clear() } catch { log("spotify: could not clear the saved sign-in: \(error)") }
        }
        invalidated = true
    }

    public func exchange(code: String, verifier: String) async throws(SpotifyAPIError) {
        let request = SpotifyHTTP.formRequest(
            url: Self.tokenURL,
            fields: [
                ("grant_type", "authorization_code"), ("code", code),
                ("redirect_uri", SpotifyPKCE.redirectURI), ("client_id", clientID),
                ("code_verifier", verifier),
            ])
        let (data, response) = try await SpotifyHTTP.send(request, using: session)
        guard (200..<300).contains(response.statusCode) else { throw .http(response.statusCode) }
        let new = try SpotifyTokens.decode(tokenResponse: data, now: now(), previousRefreshToken: nil)
        adopt(new)
        report(.ok)
    }

    public func accessToken() async throws(SpotifyAPIError) -> String {
        guard !invalidated, let current = tokens else { throw .signedOut }
        if current.expiresAt.timeIntervalSince(now()) > Self.refreshMargin { return current.accessToken }
        return try await refresh().accessToken
    }

    /// For a 401: refreshes unless another caller already replaced the rejected token.
    public func forceRefresh(rejecting rejected: String) async throws(SpotifyAPIError) -> String {
        guard let current = tokens else { throw .signedOut }
        if current.accessToken != rejected { return current.accessToken }
        return try await refresh().accessToken
    }

    // MARK: Refresh

    /// Callers share one in-flight refresh. It runs as its own task that fetches and saves, so a caller
    /// that is cancelled cannot lose a refresh token the server has already rotated. A sign-out during
    /// the refresh gives `.signedOut`, whatever the cancelled request reported.
    private func refresh() async throws(SpotifyAPIError) -> SpotifyTokens {
        guard !invalidated else { throw .signedOut }
        let task: Task<Result<SpotifyTokens, SpotifyAPIError>, Never>
        if let existing = refreshing?.task {
            task = existing
        } else {
            guard let refreshToken = tokens?.refreshToken else { throw .signedOut }
            let id = UUID()
            task = Task {
                let result = await self.performRefresh(refreshToken)
                self.refreshFinished(id)
                return result
            }
            refreshing = (id, task)
        }
        let result = await task.value
        guard !invalidated else { throw .signedOut }
        return try result.get()
    }

    private func refreshFinished(_ id: UUID) {
        if refreshing?.id == id { refreshing = nil }
    }

    private func performRefresh(_ refreshToken: String) async -> Result<SpotifyTokens, SpotifyAPIError> {
        let request = SpotifyHTTP.formRequest(
            url: Self.tokenURL,
            fields: [("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID)])
        do throws(SpotifyAPIError) {
            let (data, response) = try await SpotifyHTTP.send(request, using: session)
            if response.statusCode == 400, Self.isInvalidGrant(data) {
                dropTokens()
                return .failure(.signedOut)
            }
            guard (200..<300).contains(response.statusCode) else { return .failure(.http(response.statusCode)) }
            let new = try SpotifyTokens.decode(
                tokenResponse: data, now: now(), previousRefreshToken: refreshToken)
            if !invalidated { adopt(new) }
            return .success(new)
        } catch {
            return .failure(error)
        }
    }

    private static func isInvalidGrant(_ data: Data) -> Bool {
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return body?["error"] as? String == "invalid_grant"
    }

    private func dropTokens() {
        guard !invalidated else { return }
        tokens = nil
        do { try store.clear() } catch { log("spotify: could not clear the saved sign-in: \(error)") }
        report(.signedOut)
    }

    /// Keeps the tokens in memory whatever the store does, so a failed save does not end the session.
    private func adopt(_ new: SpotifyTokens) {
        guard !invalidated else { return }
        tokens = new
        do { try store.save(new) } catch { log("spotify: could not save the sign-in: \(error)") }
    }

    private func report(_ status: SpotifyAPIStatus) {
        if !invalidated { onStatus(status) }
    }
}
