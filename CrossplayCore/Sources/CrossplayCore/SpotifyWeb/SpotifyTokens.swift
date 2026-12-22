import Foundation

public struct SpotifyTokens: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date
    public let scope: String

    public init(accessToken: String, refreshToken: String, expiresAt: Date, scope: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scope = scope
    }

    private struct Response: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double
        let scope: String?
    }

    /// Reads a token response. A refresh response without a new refresh token keeps the previous one.
    public static func decode(
        tokenResponse: Data, now: Date, previousRefreshToken: String?
    ) throws(SpotifyAPIError) -> SpotifyTokens {
        guard let response = try? JSONDecoder().decode(Response.self, from: tokenResponse),
            let refresh = response.refresh_token ?? previousRefreshToken
        else { throw .malformed }
        return SpotifyTokens(
            accessToken: response.access_token, refreshToken: refresh,
            expiresAt: now.addingTimeInterval(response.expires_in), scope: response.scope ?? "")
    }
}

/// Where the tokens are kept between launches. The app supplies a Keychain store.
public protocol SpotifyTokenStore: Sendable {
    func load() throws -> SpotifyTokens?
    func save(_ tokens: SpotifyTokens) throws
    func clear() throws
}
