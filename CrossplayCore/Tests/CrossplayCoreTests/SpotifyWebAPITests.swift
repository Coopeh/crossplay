import Foundation
import Synchronization
import Testing

@testable import CrossplayCore

extension StubbedNetwork {
    struct WebAPITests {
        private let clock = TestClock()
        private let queueJSON = "{\"currently_playing\":null,\"queue\":[\(SpotifyQueueTests.item(id: "n1"))]}"

        private func api(
            store: SpotifyTokenStore? = nil, onStatus: @escaping @Sendable (SpotifyAPIStatus) -> Void = { _ in }
        ) -> SpotifyWebAPI {
            let tokens = SpotifyTokens(
                accessToken: "a0", refreshToken: "r0", expiresAt: clock.now.addingTimeInterval(3600),
                scope: SpotifyPKCE.scopes)
            let session = StubURLProtocol.session()
            let authorizer = SpotifyAuthorizer(
                clientID: "cid", store: store ?? InMemoryTokenStore(tokens), session: session,
                now: { [clock] in clock.now })
            return SpotifyWebAPI(
                authorizer: authorizer, session: session, now: { [clock] in clock.now }, onStatus: onStatus)
        }

        @Test func readsTheQueueWithABearerToken() async throws {
            StubURLProtocol.reset { [queueJSON] _ in StubReply(body: queueJSON) }
            let queue = try await api().queue()
            #expect(queue.upcoming.map(\.spotifyID) == ["spotify:track:n1"])
            let request = try #require(StubURLProtocol.requests.first)
            #expect(request.url.absoluteString == "https://api.spotify.com/v1/me/player/queue")
            #expect(request.headers["Authorization"] == "Bearer a0")
        }

        @Test func aNoContentQueueIsEmpty() async throws {
            StubURLProtocol.reset { _ in StubReply(status: 204) }
            #expect(try await api().queue() == .empty)
        }

        @Test func readsATracksIsrcFromItsUri() async throws {
            StubURLProtocol.reset { _ in StubReply(body: SpotifyQueueTests.item(id: "abc", isrc: "GBXYZ0000001")) }
            let isrc = try await api().isrc(forTrackID: "spotify:track:abc")
            #expect(isrc == "GBXYZ0000001")
            #expect(StubURLProtocol.requests.first?.url.absoluteString == "https://api.spotify.com/v1/tracks/abc")
        }

        @Test func aTrackWithoutAnIsrcGivesNil() async throws {
            StubURLProtocol.reset { _ in StubReply(body: SpotifyQueueTests.item(id: "abc", isrc: nil)) }
            #expect(try await api().isrc(forTrackID: "spotify:track:abc") == nil)
        }

        @Test func aGarbledBodyIsMalformed() async {
            StubURLProtocol.reset { _ in StubReply(body: "nope") }
            await #expect(throws: SpotifyAPIError.malformed) { try await api().queue() }
        }

        @Test func a401RefreshesAndRetriesOnce() async throws {
            StubURLProtocol.reset { [queueJSON] request in
                if request.url.host == "accounts.spotify.com" {
                    return StubReply(body: tokenBody(access: "a1", refresh: "r1"))
                }
                return request.headers["Authorization"] == "Bearer a1"
                    ? StubReply(body: queueJSON) : StubReply(status: 401)
            }
            #expect(try await api().queue().upcoming.count == 1)
            let hosts = StubURLProtocol.requests.map { $0.url.host ?? "" }
            #expect(hosts == ["api.spotify.com", "accounts.spotify.com", "api.spotify.com"])
        }

        @Test func aSecond401Throws() async {
            StubURLProtocol.reset { request in
                request.url.host == "accounts.spotify.com"
                    ? StubReply(body: tokenBody(access: "a1", refresh: "r1")) : StubReply(status: 401)
            }
            await #expect(throws: SpotifyAPIError.http(401)) { try await api().queue() }
            #expect(StubURLProtocol.requests.count == 3)
        }

        @Test func a429BlocksCallsUntilRetryAfterWithoutTouchingTheNetwork() async throws {
            let limited = Mutex(true)
            StubURLProtocol.reset { [queueJSON] _ in
                limited.withLock { $0 }
                    ? StubReply(status: 429, headers: ["Retry-After": "7"], body: "{\"error\":\"slow down\"}")
                    : StubReply(body: queueJSON)
            }
            let api = api()
            let until = clock.now.addingTimeInterval(7)
            await #expect(throws: SpotifyAPIError.rateLimited(until: until)) { try await api.queue() }
            limited.withLock { $0 = false }
            clock.advance(3)
            await #expect(throws: SpotifyAPIError.rateLimited(until: until)) { try await api.queue() }
            #expect(StubURLProtocol.requests.count == 1)
            clock.advance(5)
            #expect(try await api.queue().upcoming.count == 1)
            #expect(StubURLProtocol.requests.count == 2)
        }

        @Test func a429WithoutRetryAfterWaitsFiveSeconds() async {
            StubURLProtocol.reset { _ in StubReply(status: 429) }
            await #expect(throws: SpotifyAPIError.rateLimited(until: clock.now.addingTimeInterval(5))) {
                try await api().queue()
            }
        }

        @Test func aQuotaErrorStopsEveryLaterCall() async {
            let statuses = Mutex<[SpotifyAPIStatus]>([])
            StubURLProtocol.reset { _ in
                StubReply(status: 429, headers: ["Retry-After": "1"], body: "{\"message\":\"QUOTA_EXCEEDED\"}")
            }
            let api = api { status in statuses.withLock { $0.append(status) } }
            await #expect(throws: SpotifyAPIError.quotaExceeded) { try await api.queue() }
            clock.advance(3600)
            await #expect(throws: SpotifyAPIError.quotaExceeded) { try await api.isrc(forTrackID: "spotify:track:x") }
            #expect(StubURLProtocol.requests.count == 1)
            #expect(statuses.withLock { $0 } == [.quotaExceeded])
        }

        @Test func anAPIStartedQuotaBlockedMakesNoCalls() async {
            StubURLProtocol.reset()
            let authorizer = SpotifyAuthorizer(
                clientID: "cid", store: InMemoryTokenStore(), session: StubURLProtocol.session())
            let api = SpotifyWebAPI(authorizer: authorizer, session: StubURLProtocol.session(), quotaExceeded: true)
            await #expect(throws: SpotifyAPIError.quotaExceeded) { try await api.queue() }
            #expect(StubURLProtocol.requests.isEmpty)
        }

        @Test func aSignedOutAuthorizerThrowsSignedOut() async {
            StubURLProtocol.reset()
            let api = SpotifyWebAPI(
                authorizer: SpotifyAuthorizer(
                    clientID: "cid", store: InMemoryTokenStore(), session: StubURLProtocol.session()),
                session: StubURLProtocol.session())
            await #expect(throws: SpotifyAPIError.signedOut) { try await api.queue() }
            #expect(StubURLProtocol.requests.isEmpty)
        }
    }
}
