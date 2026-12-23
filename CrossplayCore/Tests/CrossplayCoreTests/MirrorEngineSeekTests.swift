import Testing
@testable import CrossplayCore

/// Mirroring "t1" in Music.app with Spotify playing at `position` seconds.
private func mirroring(at position: Double) -> Harness {
    var h = Harness()
    _ = h.spotify(position: position)
    h.send(.enabled)
    h.send(.matched(spotifyID: "t1", makeRef()))
    h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: position))
    _ = h.spotify(position: position)
    return h
}

@Suite("MirrorEngine: seeks, restarts and repeat-one")
struct MirrorEngineSeekTests {
    @Test("snapshots that advance with the clock change nothing")
    func steadyPlayback() {
        var h = mirroring(at: 10)
        #expect(h.spotify(position: 11, after: 1).isEmpty)
    }

    @Test("a forward seek moves Music to the new position")
    func forwardSeek() {
        var h = mirroring(at: 10)
        #expect(h.spotify(position: 60, after: 1) == [.setMusicPosition(60)])
    }

    @Test("a restart from the start moves Music back")
    func backwardSeek() {
        var h = mirroring(at: 90)
        #expect(h.spotify(position: 0.5, after: 1) == [.setMusicPosition(0.5)])
    }

    @Test("drift within the tolerance is ignored")
    func driftWithinTolerance() {
        var h = mirroring(at: 10)
        #expect(h.spotify(position: 13.5, after: 1).isEmpty)
    }

    @Test("a seek while resolving or staging does nothing")
    func seekBeforeMirroring() {
        var resolving = Harness.resolving()
        #expect(resolving.spotify(position: 90, after: 1).isEmpty)
        var staging = Harness.staging()
        #expect(staging.spotify(position: 90, after: 1).isEmpty)
        #expect(staging.engine.status == .staging)
    }

    @Test("a position change while Spotify is paused does nothing")
    func seekWhilePaused() {
        var h = Harness.mirroring()
        #expect(h.spotify(.paused, position: 30, after: 1) == [.pauseMusic])
        #expect(h.spotify(.paused, position: 120, after: 1).isEmpty)
    }

    @Test("resuming at a different position resumes Music and moves it")
    func seekDuringPause() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 30, after: 1)
        #expect(h.spotify(position: 100, after: 5) == [.resumeMusic, .setMusicPosition(100)])
    }

    @Test("a small move while paused resumes without moving Music")
    func smallMoveWhilePaused() {
        var h = Harness.mirroring()
        #expect(h.spotify(.paused, position: 30, after: 1) == [.pauseMusic])
        #expect(h.spotify(.paused, position: 32, after: 1).isEmpty)
        #expect(h.spotify(position: 32, after: 2) == [.resumeMusic])
    }

    @Test("a pause forwarded from Music records where it stopped")
    func forwardedPauseThenSeek() {
        var h = Harness.mirroring()
        // The user pauses in Music.app; Crossplay forwards it and Spotify then reports paused.
        #expect(
            h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 40), after: 10)
                == [.forwardToSpotify(.pause)])
        #expect(h.spotify(.paused, position: 40, after: 0.2).isEmpty)
        #expect(h.spotify(.paused, position: 150, after: 1).isEmpty)
        #expect(h.spotify(position: 150, after: 2) == [.resumeMusic, .setMusicPosition(150)])
    }

    @Test("Music started while Spotify is paused follows a seek made before the resume")
    func seekAfterPausedStart() {
        var h = Harness.stagingWithoutHold()
        #expect(h.spotify(.paused, position: 31, after: 1).isEmpty)
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 31))
                == [.setMusicPosition(31), .muteSpotify, .pauseMusic])
        #expect(h.spotify(.paused, position: 120, after: 1).isEmpty)
        #expect(h.spotify(position: 120, after: 2) == [.resumeMusic, .setMusicPosition(120)])
    }

    @Test("a seek published while paused still moves Music on resume")
    func seekPublishedWhilePaused() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 30, after: 1)
        #expect(h.spotify(.paused, position: 120, after: 1).isEmpty)
        #expect(h.spotify(position: 120, after: 2) == [.resumeMusic, .setMusicPosition(120)])
    }

    // Rule 13, then a restart of the same track
    @Test("repeat-one restarts the mirrored track in Music")
    func repeatOne() {
        var h = Harness.mirroring()
        // Spotify plays on to the end of the track while Music.app is mirroring it.
        #expect(h.spotify(position: 198, after: 168).isEmpty)
        // Music's version ends first: another track starts, Spotify is near the end, so Music is paused.
        let other = h.send(
            .music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 199), after: 1)
        #expect(other == [.pauseMusic])
        // Spotify repeats the same track from the start.
        #expect(
            h.spotify(position: 0.3, after: 1) == [
                .playMusic(makeRef(), from: 0.3),
                .startMusicTimeout(spotifyID: "t1", seconds: MirrorEngine.startTimeoutSeconds),
            ])
        #expect(h.engine.status == .staging)
        // Music confirms the mirrored track again.
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 0.8), after: 0.5)
                == [.setMusicPosition(0.8), .muteSpotify])
        #expect(h.engine.status == .playingInMusic)
    }

    /// Music.app stops at the natural end of the mirrored track; `hex` is what it reports.
    private func repeatAfterStop(reporting hex: String?) {
        var h = Harness.mirroring()
        #expect(h.spotify(position: 198, after: 168).isEmpty)
        #expect(
            h.send(.music(state: .stopped, persistentIDHex: hex, spotifyPositionSeconds: 199), after: 1)
                .isEmpty)
        #expect(
            h.spotify(position: 0.3, after: 1) == [
                .playMusic(makeRef(), from: 0.3),
                .startMusicTimeout(spotifyID: "t1", seconds: MirrorEngine.startTimeoutSeconds),
            ])
    }

    @Test("repeat-one restarts after Music ran out of tracks")
    func repeatOneAfterNilStop() {
        repeatAfterStop(reporting: nil)
    }

    @Test("repeat-one restarts after Music stopped on the mirrored track")
    func repeatOneAfterStopOnMirrored() {
        repeatAfterStop(reporting: hexA)
    }

    @Test("Music stopping with no track mid-song only asks for a check, and a later seek still moves it")
    func nilStopMidTrack() {
        var h = Harness.mirroring()
        #expect(
            h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: 60), after: 1) == [
                .checkMusicStopped(spotifyID: "t1", afterSeconds: MirrorEngine.stopGraceSeconds)
            ])
        #expect(h.spotify(position: 33, after: 0).isEmpty)
        #expect(h.spotify(position: 90, after: 1) == [.setMusicPosition(90)])
    }

    @Test("a jump to another track is a track change, not a seek")
    func differentTrack() {
        var h = mirroring(at: 10)
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 60, after: 1) == [
                .pauseMusic, .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
    }
}
