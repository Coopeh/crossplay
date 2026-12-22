import Foundation

/// Why a Spotify Web API call, or a token request, did not give a result.
public enum SpotifyAPIError: Error, Sendable, Equatable {
    /// No usable sign-in: never signed in, or the refresh token was rejected.
    case signedOut
    /// Spotify asked for a pause; no call is made before `until`.
    case rateLimited(until: Date)
    /// The app's quota is used up. Calls stop until the app restarts.
    case quotaExceeded
    case http(Int)
    case transport(String)
    case malformed
    /// The caller was cancelled. Callers rethrow it as `CancellationError`.
    case cancelled
}

/// A change in what the API says about the sign-in, for the settings status line.
public enum SpotifyAPIStatus: Sendable, Equatable {
    case ok
    case signedOut
    case quotaExceeded
}

/// Why the authorization callback did not give a code.
public enum SpotifyAuthError: Error, Sendable, Equatable {
    case stateMismatch
    /// The `error` query item Spotify sent, for example `access_denied`.
    case denied(String)
    case missingCode
}
