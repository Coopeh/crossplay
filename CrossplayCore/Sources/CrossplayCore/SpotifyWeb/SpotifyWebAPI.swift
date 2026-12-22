import Foundation

/// The Spotify Web API calls Crossplay makes: the playback queue and a track's ISRC.
///
/// A 401 forces one token refresh and retries once. A 429 blocks every call until its `Retry-After`
/// has passed, without touching the network; a 429 that says `QUOTA_EXCEEDED` blocks them until the app
/// restarts.
public actor SpotifyWebAPI {
    private static let base = "https://api.spotify.com/v1"
    private static let defaultRetryAfter: TimeInterval = 5

    private let authorizer: SpotifyAuthorizer
    private let session: URLSession
    private let now: @Sendable () -> Date
    private let onStatus: @Sendable (SpotifyAPIStatus) -> Void
    private var blockedUntil: Date?
    private var quotaExceeded = false

    public init(
        authorizer: SpotifyAuthorizer, session: URLSession = .shared,
        now: @escaping @Sendable () -> Date = { Date() },
        onStatus: @escaping @Sendable (SpotifyAPIStatus) -> Void = { _ in },
        quotaExceeded: Bool = false
    ) {
        self.authorizer = authorizer
        self.session = session
        self.now = now
        self.onStatus = onStatus
        self.quotaExceeded = quotaExceeded
    }

    /// An empty queue when nothing is playing on any device (HTTP 204).
    public func queue() async throws(SpotifyAPIError) -> SpotifyQueue {
        let (data, status) = try await get("/me/player/queue")
        guard status != 204 else { return .empty }
        do { return try SpotifyQueue.decode(data) } catch { throw .malformed }
    }

    /// The track's ISRC, from `spotify:track:<id>`; nil when Spotify lists none.
    public func isrc(forTrackID spotifyID: String) async throws(SpotifyAPIError) -> String? {
        let id = spotifyID.split(separator: ":").last.map(String.init) ?? spotifyID
        guard !id.isEmpty else { throw .malformed }
        let (data, _) = try await get("/tracks/\(id)")
        do { return try SpotifyQueue.decodeISRC(data) } catch { throw .malformed }
    }

    // MARK: Requests

    private func get(_ path: String) async throws(SpotifyAPIError) -> (Data, Int) {
        try checkAllowed()
        var token = try await authorizer.accessToken()
        var refreshed = false
        while true {
            // Checked before every send, so a retry after a refresh respects a pause set meanwhile.
            try checkAllowed()
            var request = URLRequest(url: URL(string: Self.base + path)!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await SpotifyHTTP.send(request, using: session)
            switch response.statusCode {
            case 200..<300:
                return (data, response.statusCode)
            case 401 where !refreshed:
                refreshed = true
                token = try await authorizer.forceRefresh(rejecting: token)
            case 429:
                throw limited(response, body: data)
            default:
                throw .http(response.statusCode)
            }
        }
    }

    private func checkAllowed() throws(SpotifyAPIError) {
        if quotaExceeded { throw .quotaExceeded }
        if let until = blockedUntil {
            if now() < until { throw .rateLimited(until: until) }
            blockedUntil = nil
        }
    }

    private func limited(_ response: HTTPURLResponse, body: Data) -> SpotifyAPIError {
        if String(decoding: body, as: UTF8.self).contains("QUOTA_EXCEEDED") {
            quotaExceeded = true
            onStatus(.quotaExceeded)
            return .quotaExceeded
        }
        let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        let until = now().addingTimeInterval(seconds ?? Self.defaultRetryAfter)
        blockedUntil = until
        return .rateLimited(until: until)
    }
}
