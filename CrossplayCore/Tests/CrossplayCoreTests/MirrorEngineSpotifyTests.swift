import Testing
@testable import CrossplayCore

@Suite("MirrorEngine: enabling, matching and Spotify events")
struct MirrorEngineSpotifyTests {
    // Rule 1
    @Test("enabling with Spotify playing locally resolves the track")
    func enablePlaying() {
        var h = Harness()
        _ = h.spotify()
        #expect(h.send(.enabled) == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack())])
        #expect(h.engine.status == .matching)
    }

    @Test("enabling with Spotify paused, stopped or unknown waits for Spotify", arguments: [
        PlaybackState.paused, .stopped,
    ])
    func enableNotPlaying(state: PlaybackState) {
        var h = Harness()
        _ = h.spotify(state)
        #expect(h.send(.enabled).isEmpty)
        #expect(h.engine.status == .waitingForSpotify)
    }

    @Test("enabling before any Spotify snapshot waits for Spotify")
    func enableUnknown() {
        var h = Harness()
        #expect(h.send(.enabled).isEmpty)
        #expect(h.engine.status == .waitingForSpotify)
    }

    @Test("a snapshot repeating the resolving track does not resolve twice")
    func repeatedSnapshot() {
        var h = Harness.resolving()
        #expect(h.spotify(position: 31).isEmpty)
    }

    @Test("starting to play after enabling while paused resolves")
    func playAfterWaiting() {
        var h = Harness()
        _ = h.spotify(.paused)
        h.send(.enabled)
        #expect(h.spotify() == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack())])
        #expect(h.engine.status == .matching)
    }

    // Rule 2
    @Test("a new track while mirroring pauses Music, holds Spotify and resolves, leaving the volume muted")
    func newTrackWhileMirroring() {
        var h = Harness.mirroring()
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0) == [
                .pauseMusic, .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        #expect(h.engine.status == .matching)
        #expect(!h.engine.isMirroring)
    }

    @Test("a new track while not mirroring holds Spotify and resolves")
    func newTrackPlain() {
        var h = Harness.resolving()
        let next = makeTrack("t2")
        #expect(h.spotify(track: next, position: 0) == [.holdSpotify, holdTimeoutAction("t2"), .resolve(next)])
    }

    @Test("a track seen before is resolved again so the coordinator can answer from cache")
    func repeatedTrackResolves() {
        var h = Harness.resolving()
        _ = h.spotify(track: makeTrack("t2"))
        #expect(
            h.spotify(track: makeTrack("t1")) == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack("t1"))])
    }

    // Rule 3
    @Test("a match for the held track plays Music at the held position, not Spotify's clock")
    func matchedPlays() {
        var h = Harness.resolving()
        let actions = h.send(.matched(spotifyID: "t1", makeRef()), after: 4)
        #expect(actions == [.playMusic(makeRef(), from: 30)])
        #expect(h.engine.status == .staging)
    }

    @Test("without a hold, a match plays Music at Spotify's estimated position with the start clock")
    func matchedPlaysWithoutHold() {
        var h = Harness.resolvingWithoutHold()
        let actions = h.send(.matched(spotifyID: "t1", makeRef()), after: 4)
        #expect(actions == [
            .playMusic(makeRef(), from: 34),
            .startMusicTimeout(spotifyID: "t1", seconds: 10),
        ])
        #expect(h.engine.status == .staging)
    }

    @Test("without a hold, a match arriving while Spotify is paused waits and holds on resume")
    func matchedWhilePaused() {
        var h = Harness.resolvingWithoutHold()
        _ = h.spotify(.paused, position: 31)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())).isEmpty)
        let resumed = h.spotify(.playing, position: 31)
        #expect(resumed == [.holdSpotify, holdTimeoutAction(), .playMusic(makeRef(), from: 31)])
        #expect(h.engine.status == .staging)
    }

    // Rule 5
    @Test("a start timeout for the current track sets an error and changes nothing else")
    func startTimeout() {
        var h = Harness.stagingWithoutHold()
        #expect(h.send(.musicStartTimedOut(spotifyID: "t1"), after: 10).isEmpty)
        guard case .error = h.engine.status else { Issue.record("expected error status"); return }
        #expect(!h.engine.isMirroring)
    }

    @Test("a start timeout after mirroring began is ignored")
    func lateTimeout() {
        var h = Harness.mirroring()
        #expect(h.send(.musicStartTimedOut(spotifyID: "t1")).isEmpty)
        #expect(h.engine.status == .playingInMusic)
    }

    @Test("a start timeout for another track is ignored")
    func otherTimeout() {
        var h = Harness.staging()
        #expect(h.send(.musicStartTimedOut(spotifyID: "old")).isEmpty)
        #expect(h.engine.status == .staging)
    }

    // Rule 6
    @Test("unmatched for the current track shows unmatched")
    func unmatched() {
        var h = Harness.resolvingWithoutHold()
        #expect(h.send(.unmatched(spotifyID: "t1")).isEmpty)
        #expect(h.engine.status == .unmatched)
    }

    @Test("failed for the current track shows the error")
    func failed() {
        var h = Harness.resolvingWithoutHold()
        #expect(h.send(.failed(spotifyID: "t1", reason: "offline")).isEmpty)
        #expect(h.engine.status == .error("offline"))
    }

    @Test("results for another track are ignored")
    func staleResults() {
        var h = Harness.resolving()
        #expect(h.send(.unmatched(spotifyID: "old")).isEmpty)
        #expect(h.send(.failed(spotifyID: "old", reason: "x")).isEmpty)
        #expect(h.send(.matched(spotifyID: "old", makeRef())).isEmpty)
        #expect(h.engine.status == .matching)
    }

    // Rule 7
    @Test("Spotify pausing while mirroring pauses Music, and resuming resumes it")
    func pauseResume() {
        var h = Harness.mirroring()
        #expect(h.spotify(.paused, position: 60) == [.pauseMusic])
        #expect(h.spotify(.playing, position: 60) == [.resumeMusic])
    }

    @Test("Spotify pausing or resuming while not mirroring touches no Music action")
    func pauseResumeNotMirroring() {
        var h = Harness.resolving()
        #expect(h.spotify(.paused).isEmpty)
        #expect(h.spotify(.playing).isEmpty)
        // Staging under a hold: the user's play gives the staging the usual start clock.
        var staging = Harness.staging()
        #expect(staging.spotify(.paused).isEmpty)
        #expect(staging.spotify(.playing) == [.startMusicTimeout(spotifyID: "t1", seconds: 10)])
    }

    // Rule 8
    @Test("Spotify playing with no output is Connect: resolves to be ready, status spotifyConnect")
    func connectOnEnable() {
        var h = Harness()
        _ = h.spotify(output: false)
        #expect(h.send(.enabled) == [.resolve(makeTrack())])
        #expect(h.engine.status == .spotifyConnect)
    }

    @Test("switching to Connect while mirroring pauses Music and restores volume")
    func connectWhileMirroring() {
        var h = Harness.mirroring()
        #expect(h.spotify(output: false) == [.pauseMusic, .restoreSpotifyVolume])
        #expect(h.engine.status == .spotifyConnect)
        #expect(!h.engine.isMirroring)
        #expect(h.spotify(output: false).isEmpty)
    }

    @Test("output becoming active again starts Music from the ready match")
    func connectBack() {
        var h = Harness.mirroring()
        _ = h.spotify(output: false)
        #expect(h.spotify() == [.holdSpotify, holdTimeoutAction(), .playMusic(makeRef(), from: 30)])
        #expect(h.engine.status == .staging)
    }

    // Rule 9
    @Test("Spotify stopping while mirroring pauses Music and waits")
    func stopped() {
        var h = Harness.mirroring()
        #expect(h.spotify(.stopped) == [.pauseMusic])
        #expect(h.engine.status == .waitingForSpotify)
    }

    @Test("Spotify stopping while not mirroring only changes status")
    func stoppedNotMirroring() {
        var h = Harness.resolvingWithoutHold()
        #expect(h.spotify(.stopped).isEmpty)
        #expect(h.engine.status == .waitingForSpotify)
    }

    @Test("Spotify stopping leaves the volume muted until the next hold ends")
    func stoppedKeepsVolumeAction() {
        var h = Harness.mirroring()
        _ = h.spotify(.stopped)
        let next = makeTrack("t2")
        #expect(h.spotify(track: next, position: 0) == [.holdSpotify, holdTimeoutAction("t2"), .resolve(next)])
        #expect(h.send(.holdTimedOut(spotifyID: "t2")) == [.restoreSpotifyVolume, .releaseSpotify(at: 0)])
    }

    // Rule 10
    @Test("disabling while mirroring pauses Music, restores volume and turns off")
    func disable() {
        var h = Harness.mirroring()
        #expect(h.send(.disabled) == [.pauseMusic, .restoreSpotifyVolume])
        #expect(h.engine.status == .off)
    }

    @Test("disabling while idle yields nothing")
    func disableIdle() {
        var h = Harness.resolvingWithoutHold()
        #expect(h.send(.disabled).isEmpty)
        #expect(h.engine.status == .off)
    }

    @Test("every event while off yields no actions")
    func offIsInert() {
        var h = Harness()
        #expect(h.spotify().isEmpty)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())).isEmpty)
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 1)).isEmpty)
        #expect(h.send(.unmatched(spotifyID: "t1")).isEmpty)
        #expect(h.send(.failed(spotifyID: "t1", reason: "x")).isEmpty)
        #expect(h.send(.musicStartTimedOut(spotifyID: "t1")).isEmpty)
        #expect(h.send(.permission(.appleMusicAccess)).isEmpty)
        #expect(h.send(.disabled).isEmpty)
        #expect(h.engine.status == .off)
    }

    @Test("Spotify state seen while off is used when enabling")
    func seenWhileOff() {
        var h = Harness()
        _ = h.spotify()
        _ = h.send(.disabled)
        #expect(h.send(.enabled) == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack())])
    }

    // Rule 14
    @Test("a blocked permission restores volume, pauses Music and shows blocked")
    func blocked() {
        var h = Harness.mirroring()
        #expect(h.send(.permission(.automation(bundleID: "com.apple.Music"))) == [.pauseMusic, .restoreSpotifyVolume])
        #expect(h.engine.status == .blocked(.automation(bundleID: "com.apple.Music")))
        #expect(h.spotify(track: makeTrack("t2")).isEmpty)
    }

    @Test("enabling again after a block starts over")
    func unblock() {
        var h = Harness.resolving()
        _ = h.send(.permission(.appleMusicAccess))
        #expect(h.engine.status == .blocked(.appleMusicAccess))
        #expect(h.send(.enabled) == [.holdSpotify, holdTimeoutAction(), .resolve(makeTrack())])
        #expect(h.engine.status == .matching)
    }

    @Test("a blocked permission with nothing to undo yields no actions")
    func blockedIdle() {
        var h = Harness.resolvingWithoutHold()
        #expect(h.send(.permission(.appleMusicAccess)).isEmpty)
    }
}
