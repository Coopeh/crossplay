import CryptoKit
import Foundation

/// An authorization request: the verifier and state to keep, and the URL to open.
public struct SpotifyAuthRequest: Sendable, Equatable {
    public let verifier: String
    public let state: String
    public let url: URL
}

/// Authorization Code with PKCE (RFC 7636) for Spotify, with no client secret.
public enum SpotifyPKCE {
    public static let redirectURI = "crossplay://callback"
    public static let scopes = "user-read-playback-state"
    public static let authorizeURL = "https://accounts.spotify.com/authorize"

    private static let unreserved = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static let verifierLength = 64
    private static let stateLength = 32

    public static func makeVerifier() -> String {
        randomString(length: verifierLength, from: unreserved)
    }

    /// Base64url, without padding, of the SHA-256 of the verifier.
    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func authorizeRequest(clientID: String) -> SpotifyAuthRequest {
        let verifier = makeVerifier()
        let state = randomString(length: stateLength, from: unreserved.filter { $0.isLetter || $0.isNumber })
        var components = URLComponents(string: authorizeURL)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge(for: verifier)),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "state", value: state),
        ]
        return SpotifyAuthRequest(verifier: verifier, state: state, url: components.url!)
    }

    /// The authorization code in the callback URL, once the state matches what was sent.
    public static func code(from callback: URL, expectedState: String) throws(SpotifyAuthError) -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == expectedState else { throw .stateMismatch }
        if let error = value("error") { throw .denied(error) }
        guard let code = value("code"), !code.isEmpty else { throw .missingCode }
        return code
    }

    private static func randomString(length: Int, from alphabet: [Character]) -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &generator)! })
    }
}
