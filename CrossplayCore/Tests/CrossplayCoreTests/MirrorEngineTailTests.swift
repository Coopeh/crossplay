import Testing
@testable import CrossplayCore

/// The song tail: Music.app finishes the old song when Spotify reaches the next track first.
@Suite struct MirrorEngineTailTests {
    private let next = makeTrack("t2")
    private let nextRef = makeRef(hexB)

    /// Mirroring "t1", then Spotify reports "t2" with t1 `secondsLeft` from its end.
    private func change(secondsLeft: Double) -> (Harness, [MirrorAction]) {
        var h = Harness.mirroring()
        _ = h.spotify(position: 200 - secondsLeft)
        let actions = h.spotify(track: makeTrack("t2"), position: 0)
        return (h, actions)
    }

    private func tailing() -> Harness { change(secondsLeft: 0.5).0 }

    private func count(_ action: MirrorAction, in actions: [MirrorAction]) -> Int {
        actions.filter { $0 == action }.count
    }

    @Test func naturalEndKeepsMusicPlayingAndStartsTheTail() {
        let (h, actions) = change(secondsLeft: 0.5)
        #expect(!actions.contains(.pauseMusic))
        #expect(actions.contains(.holdSpotify))
        #expect(actions.contains(.resolve(next)))
        #expect(actions.contains(.startTail(spotifyID: "t2", persistentIDHex: hexA, maxSeconds: MirrorEngine.maxTailSeconds)))
        #expect(h.engine.tail == MirrorEngine.Tail(hex: hexA, spotifyID: "t2"))
    }

    @Test func aSkipMidSongPausesMusicAsBefore() {
        let (h, actions) = change(secondsLeft: 30)
        #expect(actions.contains(.pauseMusic))
        #expect(!actions.contains { if case .startTail = $0 { true } else { false } })
        #expect(h.engine.tail == nil)
    }

    @Test func aMatchDuringTheTailWaitsAndTheTailEndStartsIt() {
        var h = tailing()
        #expect(h.send(.matched(spotifyID: "t2", nextRef)) == [])
        #expect(h.engine.status == .staging)
        #expect(h.send(.tailEnded(spotifyID: "t2")) == [.playMusic(nextRef, from: 0)])
        #expect(h.engine.tail == nil)
    }

    @Test func theTailEndingBeforeTheMatchPausesMusicAndWaitsForTheMatch() {
        var h = tailing()
        #expect(h.send(.tailEnded(spotifyID: "t2")) == [.pauseMusic])
        #expect(h.engine.tail == nil)
        #expect(h.send(.matched(spotifyID: "t2", nextRef)) == [.playMusic(nextRef, from: 0)])
    }

    @Test func musicPausingEndsTheTailAndStagesAMatch() {
        var h = tailing()
        h.send(.matched(spotifyID: "t2", nextRef))
        let actions = h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: nil))
        #expect(actions == [.playMusic(nextRef, from: 0)])
        #expect(h.engine.tail == nil)
    }

    @Test func musicPlayingAnotherSongEndsTheTail() {
        var h = tailing()
        h.send(.matched(spotifyID: "t2", nextRef))
        let actions = h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: nil))
        #expect(actions == [.playMusic(nextRef, from: 0)])
        #expect(h.engine.tail == nil)
    }

    @Test func musicStoppingBeforeTheMatchEndsTheTailAndPausesMusic() {
        var h = tailing()
        #expect(h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: nil)) == [.pauseMusic])
        #expect(h.engine.tail == nil)
        #expect(h.send(.matched(spotifyID: "t2", nextRef)) == [.playMusic(nextRef, from: 0)])
    }

    @Test func musicPlayingAnotherSongBeforeTheMatchPausesMusic() {
        var h = tailing()
        #expect(h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: nil)) == [.pauseMusic])
        #expect(h.engine.tail == nil)
        #expect(h.send(.matched(spotifyID: "t2", nextRef)) == [.playMusic(nextRef, from: 0)])
    }

    @Test func musicPlayingTheTailSongIsIgnored() {
        var h = tailing()
        h.send(.matched(spotifyID: "t2", nextRef))
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: nil)) == [])
        #expect(h.engine.tail != nil)
    }

    @Test func aSkipDuringTheTailPausesMusicOnceAndClearsIt() {
        var h = tailing()
        let actions = h.spotify(track: makeTrack("t3"), position: 0)
        #expect(count(.pauseMusic, in: actions) == 1)
        #expect(h.engine.tail == nil)
        #expect(!actions.contains { if case .startTail = $0 { true } else { false } })
    }

    @Test func pressingPlayInSpotifyDuringTheTailStopsMusic() {
        var h = tailing()
        _ = h.spotify(.paused, track: next, position: 0)
        let actions = h.spotify(.playing, track: next, position: 0)
        #expect(count(.pauseMusic, in: actions) == 1)
        #expect(h.engine.tail == nil)
    }

    @Test func disablingDuringTheTailPausesMusic() {
        var h = tailing()
        let actions = h.send(.disabled)
        #expect(count(.pauseMusic, in: actions) == 1)
        #expect(h.engine.tail == nil)
    }

    @Test func aHoldTimeoutDuringTheTailPausesMusicOnceAndReleases() {
        var h = tailing()
        let actions = h.send(.holdTimedOut(spotifyID: "t2"), after: 10)
        #expect(count(.pauseMusic, in: actions) == 1)
        #expect(actions.contains { if case .releaseSpotify = $0 { true } else { false } })
        #expect(h.engine.tail == nil)
    }

    @Test func aFailedHoldDuringTheTailPausesMusic() {
        var h = tailing()
        let actions = h.send(.holdFailed(spotifyID: "t2"))
        #expect(count(.pauseMusic, in: actions) == 1)
        #expect(h.engine.tail == nil)
    }

    @Test func aStaleTailEndIsIgnored() {
        var h = tailing()
        #expect(h.send(.tailEnded(spotifyID: "other")) == [])
        #expect(h.engine.tail != nil)
    }
}
