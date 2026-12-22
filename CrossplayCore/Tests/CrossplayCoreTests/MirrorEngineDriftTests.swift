import Testing
@testable import CrossplayCore

/// Music.app's position is checked against Spotify's.
@Suite struct MirrorEngineDriftTests {
    @Test func aPositionWithinToleranceGivesNothing() {
        var h = Harness.mirroring()
        // Spotify's snapshot said 30 s five seconds ago, so it is at 35 s now.
        #expect(h.send(.musicPosition(33), after: 5) == [])
    }

    @Test func aPositionOffByMoreThanToleranceResyncs() {
        var h = Harness.mirroring()
        let actions = h.send(.musicPosition(2), after: 5)
        #expect(actions.count == 1)
        guard case .setMusicPosition(let target)? = actions.first else {
            Issue.record("expected setMusicPosition, got \(actions)")
            return
        }
        #expect(abs(target - 35) < 0.01)
    }

    @Test func aPositionIsIgnoredWhileHeld() {
        var h = Harness.resolving()
        #expect(h.send(.musicPosition(2), after: 5) == [])
    }

    @Test func aPositionIsIgnoredWhileStaging() {
        var h = Harness.staging()
        #expect(h.send(.musicPosition(2), after: 5) == [])
    }

    @Test func aPositionIsIgnoredWhileSpotifyIsPaused() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 30, after: 5)
        #expect(h.send(.musicPosition(2)) == [])
    }

    @Test func aPositionIsIgnoredWhileMusicIsPaused() {
        var h = Harness.mirroring()
        _ = h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 30), after: 5)
        #expect(h.send(.musicPosition(2)) == [])
    }

    @Test func aPositionIsIgnoredWhileAnEchoIsPending() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 30, after: 5)
        _ = h.spotify(.playing, position: 30, after: 1)
        // The resume put a playing echo in the pending list.
        #expect(h.send(.musicPosition(2), after: 0.5) == [])
    }

    @Test func aPositionIsIgnoredWhenNothingIsMirrored() {
        var h = Harness()
        #expect(h.send(.musicPosition(2)) == [])
        var r = Harness.resolving()
        #expect(r.send(.musicPosition(2)) == [])
    }
}
