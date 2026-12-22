import Testing
@testable import CrossplayCore

private let holdTimeout = MirrorEngine.maxHoldSeconds

func holdTimeoutAction(_ id: String = "t1") -> MirrorAction {
    .startHoldTimeout(spotifyID: id, seconds: holdTimeout)
}

/// Enabled with Spotify playing "t1" at `position`: the hold is open and not yet confirmed.
func holding(at position: Double = 30) -> Harness {
    var h = Harness()
    _ = h.spotify(position: position)
    h.send(.enabled)
    return h
}

@Suite("MirrorEngine: the clean start")
struct MirrorEngineHoldTests {
    @Test("a new song pauses Spotify, starts in Music at 0, then mutes and releases Spotify")
    func cleanStart() {
        var h = Harness()
        _ = h.spotify(position: 1)
        #expect(h.send(.enabled) == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack())])
        #expect(h.engine.status == .matching)
        #expect(h.spotify(.paused, position: 1, after: 0.2).isEmpty)
        #expect(h.send(.matched(spotifyID: "t1", makeRef()), after: 0.3) == [.playMusic(makeRef(), from: 0)])
        #expect(h.engine.status == .staging)
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 1), after: 0.2)
                == [.muteSpotify, .releaseSpotify(at: 0)])
        #expect(h.engine.status == .playingInMusic)
        #expect(h.engine.isMirroring)
        #expect(h.engine.hold == nil)
        // Spotify's own snapshot after the release changes nothing: no seek, no position set.
        #expect(h.spotify(position: 0.4, after: 0.3).isEmpty)
    }

    @Test("a song that has played 3 seconds or more starts in Music at that position")
    func midSongStart() {
        var h = holding(at: 80)
        #expect(h.send(.matched(spotifyID: "t1", makeRef()), after: 2) == [.playMusic(makeRef(), from: 80)])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 80))
                == [.muteSpotify, .releaseSpotify(at: 80)])
        var early = holding(at: 2.9)
        #expect(early.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 0)])
        var late = holding(at: 3)
        #expect(late.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 3)])
    }

    @Test("a song that played while the hold was being set uses the estimated position")
    func startUsesEstimate() {
        var h = Harness()
        _ = h.spotify(position: 1)
        #expect(h.send(.enabled, after: 4) == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack())])
        #expect(h.engine.hold?.position == 5)
    }

    @Test("a ready match on the return from Connect holds and stages at once")
    func readyOnReturn() {
        var h = Harness.mirroring()
        #expect(h.spotify(output: false, after: 1) == [.pauseMusic, .restoreSpotifyVolume])
        #expect(
            h.spotify(position: 40, output: true, after: 2) == [
                .holdSpotify, holdTimeoutAction(), .playMusic(makeRef(), from: 40),
            ])
        #expect(h.engine.status == .staging)
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 41), after: 1)
                == [.muteSpotify, .releaseSpotify(at: 40)])
    }

    @Test("a muted Spotify stays muted through the hold of the next song")
    func mutedStaysMuted() {
        var h = Harness.mirroring()
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0, after: 1) == [
                .pauseMusic, .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        #expect(h.send(.matched(spotifyID: "t2", makeRef(hexB))) == [.playMusic(makeRef(hexB), from: 0)])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 0), after: 1)
                == [.muteSpotify, .releaseSpotify(at: 0)])
    }

    @Test("staging under a hold starts no Music start timeout")
    func noSecondClock() {
        var h = holding()
        let actions = h.send(.matched(spotifyID: "t1", makeRef()))
        #expect(!actions.contains { if case .startMusicTimeout = $0 { true } else { false } })
    }

    // MARK: Reading Spotify's snapshots during the hold

    @Test("Spotify's paused snapshot is Crossplay's own echo and changes nothing")
    func pausedEcho() {
        var h = holding()
        #expect(h.engine.hold?.confirmed == false)
        #expect(h.spotify(.paused, position: 30, after: 0.2).isEmpty)
        #expect(h.engine.hold?.confirmed == true)
        #expect(h.engine.status == .matching)
        #expect(h.spotify(.paused, position: 30, after: 0.2).isEmpty)
    }

    @Test("the confirming pause at another position moves the start there: the estimate predates a seek")
    func confirmingPauseMovesStart() {
        var h = holding(at: 92)
        #expect(h.spotify(.paused, position: 165, after: 0.3).isEmpty)
        #expect(h.engine.hold?.confirmed == true)
        #expect(h.engine.hold?.position == 165)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 165)])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 165))
                == [.muteSpotify, .releaseSpotify(at: 165)])
    }

    @Test("a confirming pause read during staging moves Music.app to where Spotify paused")
    func confirmingPauseDuringStaging() {
        var h = holding(at: 92)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 92)])
        #expect(h.spotify(.paused, position: 165, after: 0.3) == [.setMusicPosition(165)])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 165))
                == [.muteSpotify, .releaseSpotify(at: 165)])
    }

    @Test("a playing snapshot before the pause is confirmed is a stale read, not a press of play")
    func stalePlayingRead() {
        var h = holding()
        #expect(h.spotify(position: 30.3, after: 0.3).isEmpty)
        #expect(h.engine.hold?.confirmed == false)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 30)])
        #expect(h.engine.hold != nil)
    }

    @Test("a paused snapshot read before the hold began does not confirm it")
    func olderPausedRead() {
        var h = holding()
        let older = SpotifyPlayback(
            state: .paused, track: makeTrack(), positionSeconds: 30, outputActive: true,
            capturedAt: t0.addingTimeInterval(-1))
        #expect(h.send(.spotify(older)).isEmpty)
        #expect(h.engine.hold?.confirmed == false)
    }

    @Test("a seek while Spotify is held moves the start and the release, and a small move does not")
    func seekWhileHeld() {
        var h = holding()
        _ = h.spotify(.paused, position: 30, after: 0.25)
        #expect(h.spotify(.paused, position: 31.5, after: 0.25).isEmpty)
        #expect(h.engine.hold?.position == 30)
        #expect(h.spotify(.paused, position: 90, after: 0.25).isEmpty)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 90)])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 90))
                == [.muteSpotify, .releaseSpotify(at: 90)])
    }

    @Test("a seek while the song is staging moves Music to the new position")
    func seekWhileStaging() {
        var h = holding()
        _ = h.spotify(.paused, position: 30, after: 0.25)
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        #expect(h.spotify(.paused, position: 90, after: 0.25) == [.setMusicPosition(90)])
        #expect(h.send(.holdTimedOut(spotifyID: "t1"), after: 10) == [.pauseMusic, .releaseSpotify(at: 90)])
    }

    @Test("the engine reports a hold from its start to its end, so the coordinator polls Spotify throughout")
    func isHolding() {
        var h = Harness()
        _ = h.spotify()
        #expect(!h.engine.isHolding)
        h.send(.enabled)
        #expect(h.engine.isHolding)
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        #expect(h.engine.isHolding)
        _ = h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 30))
        #expect(!h.engine.isHolding)
        var timedOut = holding()
        _ = timedOut.send(.holdTimedOut(spotifyID: "t1"))
        #expect(!timedOut.engine.isHolding)
    }

    @Test("a stopped read while held is ignored and the hold is kept")
    func stoppedWhileHeld() {
        var h = holding()
        #expect(h.spotify(.stopped, after: 1).isEmpty)
        #expect(h.engine.hold != nil)
        #expect(h.engine.status == .matching)
        #expect(h.engine.currentTrackID == "t1")
        #expect(h.send(.holdTimedOut(spotifyID: "t1"), after: 9) == [.releaseSpotify(at: 30)])
    }

    // MARK: The user presses play during the hold

    @Test("play after the pause is confirmed ends the hold and falls back to the cut-over")
    func userPressesPlay() {
        var h = holding()
        _ = h.spotify(.paused, after: 0.25)
        #expect(h.spotify(position: 30.5, after: 0.5).isEmpty)
        #expect(h.engine.hold == nil)
        // The match now starts Music at Spotify's position with the usual start clock.
        #expect(
            h.send(.matched(spotifyID: "t1", makeRef()), after: 1) == [
                .playMusic(makeRef(), from: 31.5),
                .startMusicTimeout(spotifyID: "t1", seconds: MirrorEngine.startTimeoutSeconds),
            ])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 32))
                == [.setMusicPosition(32), .muteSpotify])
    }

    @Test("play while the song is staging gives it the usual start clock, and the volume comes back")
    func userPressesPlayWhileStaging() {
        var h = Harness.mirroring()
        let next = makeTrack("t2")
        _ = h.spotify(track: next, position: 0, after: 1)
        _ = h.send(.matched(spotifyID: "t2", makeRef(hexB)))
        _ = h.spotify(.paused, track: next, position: 0, after: 0.2)
        #expect(
            h.spotify(track: next, position: 0.3, after: 0.5) == [
                .restoreSpotifyVolume,
                .startMusicTimeout(spotifyID: "t2", seconds: MirrorEngine.startTimeoutSeconds),
            ])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 1))
                == [.setMusicPosition(1), .muteSpotify])
    }

    // MARK: Rapid skips

    @Test("skipping to another playing song starts a second hold and ignores the first match")
    func skipWhilePlaying() {
        var h = holding()
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0, after: 1) == [
                .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        #expect(h.engine.hold?.spotifyID == "t2")
        #expect(h.send(.matched(spotifyID: "t1", makeRef())).isEmpty)
        #expect(h.send(.matched(spotifyID: "t2", makeRef(hexB))) == [.playMusic(makeRef(hexB), from: 0)])
    }

    @Test("skipping while the first song is staging pauses Music for it")
    func skipWhileStaging() {
        var h = holding()
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0, after: 1) == [
                .pauseMusic, .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 0)).isEmpty)
    }

    @Test("Spotify staying paused on the next song re-holds it from 0 without pausing again")
    func skipWhilePaused() {
        var h = holding()
        _ = h.spotify(.paused, after: 0.2)
        let next = makeTrack("t2")
        #expect(h.spotify(.paused, track: next, position: 0, after: 1) == [holdTimeoutAction("t2"), .resolve(next)])
        #expect(h.engine.currentTrackID == "t2")
        #expect(h.engine.hold == .init(position: 0, spotifyID: "t2", startedAt: h.now, confirmed: true))
        #expect(h.engine.status == .matching)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())).isEmpty)
        #expect(h.send(.matched(spotifyID: "t2", makeRef(hexB))) == [.playMusic(makeRef(hexB), from: 0)])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 0))
                == [.muteSpotify, .releaseSpotify(at: 0)])
        // The old song's timer is stale.
        #expect(h.send(.holdTimedOut(spotifyID: "t1")).isEmpty)
    }

    @Test("re-holding a staged song pauses the Music track that was asked for")
    func reHoldWhileStaging() {
        var h = holding()
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        _ = h.spotify(.paused, after: 0.2)
        let next = makeTrack("t2")
        #expect(
            h.spotify(.paused, track: next, position: 0, after: 1) == [
                .pauseMusic, holdTimeoutAction("t2"), .resolve(next),
            ])
    }

    @Test("Spotify starting to play the next song while paused by the hold starts a fresh hold")
    func skipThenPlay() {
        var h = holding()
        _ = h.spotify(.paused, after: 0.2)
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0, after: 1) == [
                .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        #expect(h.engine.hold?.confirmed == false)
    }

    // MARK: Connect

    @Test("Connect never holds")
    func connectNeverHolds() {
        var h = Harness()
        _ = h.spotify(output: false)
        #expect(h.send(.enabled) == [.resolve(makeTrack())])
        #expect(h.engine.hold == nil)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())).isEmpty)
        #expect(h.spotify(track: makeTrack("t2"), position: 0, output: false, after: 1) == [.resolve(makeTrack("t2"))])
        #expect(h.engine.hold == nil)
    }

    @Test("Connect before the pause is confirmed releases Spotify in case the pause lands late")
    func connectBeforeConfirm() {
        var h = holding()
        #expect(h.spotify(output: false, after: 1) == [.releaseSpotify(at: 30)])
        #expect(h.engine.hold == nil)
        #expect(h.engine.status == .spotifyConnect)
    }

    @Test("Connect after the pause is confirmed leaves Spotify alone")
    func connectAfterConfirm() {
        var h = holding()
        _ = h.spotify(.paused, after: 0.2)
        #expect(h.spotify(output: false, after: 1).isEmpty)
        #expect(h.engine.hold == nil)
        #expect(h.engine.status == .spotifyConnect)
    }
}
