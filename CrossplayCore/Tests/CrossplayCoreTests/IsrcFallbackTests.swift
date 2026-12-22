import Synchronization
import Testing

@testable import CrossplayCore

struct IsrcFallbackTests {
    private struct Other: Error {}

    /// Counts calls to the two catalog lookups.
    private final class Calls: Sendable {
        let byISRC = Mutex(0)
        let byTitle = Mutex(0)
    }

    private func run(
        _ calls: Calls, lookup: @escaping () async throws -> IsrcAnswer,
        isrcHit: String? = nil, titleHit: String? = "title"
    ) async throws -> IsrcResolution<String> {
        try await IsrcFallback.resolve(
            isrcLookup: lookup,
            catalogByISRC: { _ in
                calls.byISRC.withLock { $0 += 1 }
                return isrcHit
            },
            titleSearch: {
                calls.byTitle.withLock { $0 += 1 }
                return titleHit
            })
    }

    @Test func signedOutUsesTheTitleSearch() async throws {
        let calls = Calls()
        let result = try await run(calls) { .signedOut }
        #expect(result.value == "title")
        #expect(result.fallback == .signedOut)
        #expect(calls.byISRC.withLock { $0 } == 0)
    }

    @Test func anAPIErrorUsesTheTitleSearch() async throws {
        let calls = Calls()
        let result = try await run(calls) { throw SpotifyAPIError.http(500) }
        #expect(result.value == "title")
        #expect(result.fallback == .apiError(.http(500)))
    }

    @Test func rateLimitAndQuotaErrorsUseTheTitleSearch() async throws {
        for error in [SpotifyAPIError.quotaExceeded, .signedOut, .malformed, .transport("down")] {
            let result = try await run(Calls()) { throw error }
            #expect(result.value == "title")
            #expect(result.fallback == .apiError(error))
        }
    }

    @Test func anIsrcLookupThatTimesOutUsesTheTitleSearch() async throws {
        let result = try await run(Calls()) { .timedOut }
        #expect(result.value == "title")
        #expect(result.fallback == .timedOut)
    }

    @Test func noIsrcUsesTheTitleSearch() async throws {
        let result = try await run(Calls()) { .noISRC }
        #expect(result.value == "title")
        #expect(result.fallback == .noISRC)
    }

    @Test func anIsrcMissUsesTheTitleSearch() async throws {
        let calls = Calls()
        let result = try await run(calls, lookup: { .isrc("X1") }, isrcHit: nil)
        #expect(result.value == "title")
        #expect(result.fallback == .isrcMiss)
        #expect(calls.byISRC.withLock { $0 } == 1)
    }

    @Test func anIsrcHitSkipsTheTitleSearch() async throws {
        let calls = Calls()
        let result = try await run(calls, lookup: { .isrc("X1") }, isrcHit: "isrc song")
        #expect(result.value == "isrc song")
        #expect(result.fallback == nil)
        #expect(calls.byTitle.withLock { $0 } == 0)
    }

    @Test func aFailedCatalogLookupUsesTheTitleSearch() async throws {
        let result = try await IsrcFallback.resolve(
            isrcLookup: { .isrc("X1") }, catalogByISRC: { _ -> String? in throw Other() },
            titleSearch: { "title" })
        #expect(result.value == "title")
        #expect(result.fallback != nil)
    }

    @Test func cancelledAPICallsPropagateWithoutATitleSearch() async {
        let calls = Calls()
        await #expect(throws: CancellationError.self) {
            _ = try await run(calls) { throw SpotifyAPIError.cancelled }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await run(calls) { throw CancellationError() }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await IsrcFallback.resolve(
                isrcLookup: { .isrc("X1") }, catalogByISRC: { _ -> String? in throw SpotifyAPIError.cancelled },
                titleSearch: { calls.byTitle.withLock { $0 += 1 }; return "title" })
        }
        #expect(calls.byTitle.withLock { $0 } == 0)
    }
}
