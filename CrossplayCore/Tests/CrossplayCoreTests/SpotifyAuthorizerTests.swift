import Foundation
import Synchronization
import Testing

@testable import CrossplayCore

/// A store whose saves fail, to check the session survives it.
private final class FailingSaveStore: SpotifyTokenStore {
    struct Failure: Error {}
    private let inner: InMemoryTokenStore

    init(_ tokens: SpotifyTokens?) { inner = InMemoryTokenStore(tokens) }

    func load() throws -> SpotifyTokens? { try inner.load() }
    func save(_ tokens: SpotifyTokens) throws { throw Failure() }
    func clear() throws { try inner.clear() }
}

private extension Result where Failure == any Error {
    func isFailure(_ expected: SpotifyAPIError) -> Bool {
        if case .failure(let error) = self { return error as? SpotifyAPIError == expected }
        return false
    }
}

extension StubbedNetwork {
    struct AuthorizerTests {
        private let clock = TestClock()

        private func tokens(expiresIn: TimeInterval = 3600, refresh: String = "r0") -> SpotifyTokens {
            SpotifyTokens(
                accessToken: "a0", refreshToken: refresh, expiresAt: clock.now.addingTimeInterval(expiresIn),
                scope: SpotifyPKCE.scopes)
        }

        private func authorizer(
            _ store: SpotifyTokenStore, onStatus: @escaping @Sendable (SpotifyAPIStatus) -> Void = { _ in }
        ) -> SpotifyAuthorizer {
            SpotifyAuthorizer(
                clientID: "cid", store: store, session: StubURLProtocol.session(), now: { [clock] in clock.now },
                onStatus: onStatus)
        }

        @Test func exchangeSendsTheFormFieldsWithoutASecretAndSavesTheTokens() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1")) }
            let store = InMemoryTokenStore()
            try await authorizer(store).exchange(code: "the code", verifier: "ver")
            let request = try #require(StubURLProtocol.requests.first)
            #expect(request.url.absoluteString == "https://accounts.spotify.com/api/token")
            #expect(request.method == "POST")
            #expect(request.form == [
                "grant_type": "authorization_code", "code": "the code", "redirect_uri": "crossplay://callback",
                "client_id": "cid", "code_verifier": "ver",
            ])
            #expect(try store.load()?.accessToken == "a1")
            #expect(try store.load()?.refreshToken == "r1")
        }

        @Test func aFreshTokenIsNotRefreshed() async throws {
            StubURLProtocol.reset()
            let auth = authorizer(InMemoryTokenStore(tokens()))
            #expect(try await auth.accessToken() == "a0")
            #expect(StubURLProtocol.requests.isEmpty)
        }

        @Test func aTokenNearExpiryIsRefreshed() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1")) }
            let auth = authorizer(InMemoryTokenStore(tokens(expiresIn: 30)))
            #expect(try await auth.accessToken() == "a1")
            let request = try #require(StubURLProtocol.requests.first)
            #expect(request.form == ["grant_type": "refresh_token", "refresh_token": "r0", "client_id": "cid"])
        }

        @Test func aRotatedRefreshTokenReplacesTheOldOne() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1")) }
            let store = InMemoryTokenStore(tokens(expiresIn: 0))
            _ = try await authorizer(store).accessToken()
            #expect(try store.load()?.refreshToken == "r1")
        }

        @Test func aRefreshWithoutANewRefreshTokenKeepsTheOldOne() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1")) }
            let store = InMemoryTokenStore(tokens(expiresIn: 0))
            _ = try await authorizer(store).accessToken()
            #expect(try store.load()?.refreshToken == "r0")
            #expect(try store.load()?.accessToken == "a1")
        }

        @Test func invalidGrantSignsOut() async throws {
            StubURLProtocol.reset { _ in StubReply(status: 400, body: "{\"error\":\"invalid_grant\"}") }
            let store = InMemoryTokenStore(tokens(expiresIn: 0))
            let statuses = Mutex<[SpotifyAPIStatus]>([])
            let auth = authorizer(store) { status in statuses.withLock { $0.append(status) } }
            await #expect(throws: SpotifyAPIError.signedOut) { try await auth.accessToken() }
            #expect(try store.load() == nil)
            #expect(await auth.isSignedIn == false)
            #expect(statuses.withLock { $0 } == [.signedOut])
        }

        @Test func otherRefreshFailuresKeepTheTokens() async throws {
            StubURLProtocol.reset { _ in StubReply(status: 503) }
            let store = InMemoryTokenStore(tokens(expiresIn: 0))
            let auth = authorizer(store)
            await #expect(throws: SpotifyAPIError.http(503)) { try await auth.accessToken() }
            #expect(try store.load() != nil)
            #expect(await auth.isSignedIn)
        }

        @Test func concurrentCallersShareOneRefresh() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1"), delay: 0.2) }
            let auth = authorizer(InMemoryTokenStore(tokens(expiresIn: 0)))
            async let first = auth.accessToken()
            async let second = auth.accessToken()
            let results = try await [first, second]
            #expect(results == ["a1", "a1"])
            #expect(StubURLProtocol.requests.count == 1)
        }

        @Test func aFailedSaveKeepsTheNewTokensInMemory() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1")) }
            let auth = authorizer(FailingSaveStore(tokens(expiresIn: 0)))
            #expect(try await auth.accessToken() == "a1")
            #expect(try await auth.accessToken() == "a1")
            #expect(StubURLProtocol.requests.count == 1)
        }

        @Test func anInvalidatedAuthorizerNeitherSavesNorClears() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1"), delay: 0.2) }
            let store = InMemoryTokenStore(tokens(expiresIn: 0))
            let auth = authorizer(store)
            let waiter = Task { try await auth.accessToken() }
            try await Task.sleep(for: .milliseconds(50))
            await auth.invalidate()
            #expect(await waiter.result.isFailure(.signedOut))
            try await Task.sleep(for: .milliseconds(300))
            #expect(try store.load()?.refreshToken == "r0")
        }

        @Test func signingOutDuringARefreshGivesTheWaiterSignedOut() async throws {
            StubURLProtocol.reset { _ in StubReply(body: tokenBody(access: "a1", refresh: "r1"), delay: 0.3) }
            let store = InMemoryTokenStore(tokens(expiresIn: 0))
            let auth = authorizer(store)
            let waiter = Task { try await auth.accessToken() }
            try await Task.sleep(for: .milliseconds(80))
            await auth.signOut()
            let outcome = await waiter.result
            #expect(outcome.isFailure(SpotifyAPIError.signedOut))
            #expect(try store.load() == nil)
        }

        @Test func signOutClearsTheStore() async throws {
            StubURLProtocol.reset()
            let store = InMemoryTokenStore(tokens())
            let auth = authorizer(store)
            await auth.signOut()
            #expect(try store.load() == nil)
            #expect(await auth.isSignedIn == false)
        }
    }
}
