import Synchronization

/// A token store that keeps the tokens in memory, for tests.
public final class InMemoryTokenStore: SpotifyTokenStore {
    private let tokens: Mutex<SpotifyTokens?>

    public init(_ tokens: SpotifyTokens? = nil) {
        self.tokens = Mutex(tokens)
    }

    public func load() throws -> SpotifyTokens? { tokens.withLock { $0 } }
    public func save(_ new: SpotifyTokens) throws { tokens.withLock { $0 = new } }
    public func clear() throws { tokens.withLock { $0 = nil } }
}
