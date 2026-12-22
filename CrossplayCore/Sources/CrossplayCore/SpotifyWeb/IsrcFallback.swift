/// What the ISRC lookup found out for a song.
public enum IsrcAnswer: Sendable, Equatable {
    case signedOut
    case isrc(String)
    /// Spotify lists no ISRC for the song.
    case noISRC
    case timedOut
}

/// Why a match fell back to the title search.
public enum FallbackReason: Sendable, Equatable {
    case signedOut, noISRC, timedOut
    /// The ISRC found no usable catalog song.
    case isrcMiss
    case apiError(SpotifyAPIError)
    case otherError(String)
}

public struct IsrcResolution<Value> {
    public let value: Value?
    /// Nil when the ISRC decided; otherwise why the title search ran.
    public let fallback: FallbackReason?
}

/// The order of the catalog match: the ISRC first, the title search for everything the ISRC cannot decide.
public enum IsrcFallback {
    /// Cancellation, from either lookup or `SpotifyAPIError.cancelled`, throws `CancellationError`
    /// and never reaches the title search. Any other error falls back to it.
    public static func resolve<Value>(
        isolation: isolated (any Actor)? = #isolation,
        isrcLookup: () async throws -> IsrcAnswer,
        catalogByISRC: (String) async throws -> Value?,
        titleSearch: () async throws -> Value?
    ) async throws -> IsrcResolution<Value> {
        let reason: FallbackReason
        do {
            switch try await isrcLookup() {
            case .signedOut: reason = .signedOut
            case .noISRC: reason = .noISRC
            case .timedOut: reason = .timedOut
            case .isrc(let isrc):
                if let hit = try await catalogByISRC(isrc) { return IsrcResolution(value: hit, fallback: nil) }
                reason = .isrcMiss
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch SpotifyAPIError.cancelled {
            throw CancellationError()
        } catch let error as SpotifyAPIError {
            return IsrcResolution(value: try await titleSearch(), fallback: .apiError(error))
        } catch {
            return IsrcResolution(value: try await titleSearch(), fallback: .otherError("\(error)"))
        }
        return IsrcResolution(value: try await titleSearch(), fallback: reason)
    }
}
