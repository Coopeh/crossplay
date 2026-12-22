import Testing
@testable import CrossplayCore

@Suite("MirrorEngine: echoes, skip direction and late starts")
struct MirrorEngineEchoTests {
    private func music(
        _ state: PlaybackState, _ hex: String? = hexA, position: Double? = 60,
        direction: SkipDirection = .unknown
    ) -> MirrorEvent {
        .music(state: state, persistentIDHex: hex, spotifyPositionSeconds: position, direction: direction)
    }

    // Rule 11: pending commands
    @Test("a quick pause then resume is not bounced back to Spotify when the echoes arrive late and in order")
    func lateEchoesInOrder() {
        var h = Harness.mirroring()
        #expect(h.spotify(.paused, position: 60) == [.pauseMusic])
        #expect(h.spotify(.playing, position: 60, after: 0.3) == [.resumeMusic])
        #expect(h.send(music(.paused), after: 0.2).isEmpty)
        #expect(h.send(music(.playing), after: 0.1).isEmpty)
    }

    @Test("a quick pause then resume is not bounced back when the echoes arrive out of order")
    func lateEchoesOutOfOrder() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        _ = h.spotify(.playing, position: 60, after: 0.3)
        #expect(h.send(music(.playing), after: 0.2).isEmpty)
        #expect(h.send(music(.paused), after: 0.1).isEmpty)
        // Both echoes consumed: a genuine user pause now goes to Spotify.
        #expect(h.send(music(.paused), after: 0.1) == [.forwardToSpotify(.pause)])
    }

    @Test("any event while a command is pending yields nothing")
    func unmatchedWhilePending() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        #expect(h.send(music(.playing), after: 0.5).isEmpty)
        #expect(h.send(music(.playing, hexB, direction: .forward), after: 0.5).isEmpty)
    }

    @Test("a pending command expires after 2 seconds and the user's action is forwarded again")
    func pendingExpires() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        _ = h.spotify(.playing, position: 60, after: 0.3)
        #expect(h.send(music(.paused), after: 2.5) == [.forwardToSpotify(.pause)])
    }

    @Test("rule 13 acts only when nothing is pending")
    func skipWhilePending() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        #expect(h.send(music(.playing, hexB, direction: .forward), after: 0.5).isEmpty)
    }

    @Test("a duplicate Spotify paused snapshot does not queue another pause")
    func duplicatePaused() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        #expect(h.spotify(.paused, position: 60, after: 0.1).isEmpty)
    }

    @Test("Spotify following a user pause forwarded from Music.app needs no pause back")
    func spotifyFollowsUser() {
        var h = Harness.mirroring()
        #expect(h.send(music(.paused, position: 50)) == [.forwardToSpotify(.pause)])
        #expect(h.spotify(.paused, position: 50, after: 0.2).isEmpty)
        #expect(h.send(music(.playing), after: 3) == [.forwardToSpotify(.play)])
        #expect(h.spotify(.playing, position: 50, after: 0.2).isEmpty)
    }

    // Rule 13: direction
    @Test("Music moving backward pauses it and skips Spotify back")
    func skipBack() {
        var h = Harness.mirroring()
        #expect(h.send(music(.playing, hexB, position: 50, direction: .backward)) == [.pauseMusic, .forwardToSpotify(.previous)])
    }

    @Test("Music moving in an unknown direction only pauses it")
    func skipUnknown() {
        var h = Harness.mirroring()
        #expect(h.send(music(.playing, hexB, position: 50, direction: .unknown)) == [.pauseMusic])
    }

    @Test("a natural end wins over the direction", arguments: [
        SkipDirection.forward, .backward,
    ])
    func endWinsOverDirection(direction: SkipDirection) {
        var near = Harness.mirroring()
        #expect(near.send(music(.playing, hexB, position: 198, direction: direction)) == [.pauseMusic])
        var missing = Harness.mirroring()
        #expect(missing.send(music(.playing, hexB, position: nil, direction: direction)) == [.pauseMusic])
    }

    // Rule 5: late start
    @Test("Music starting the song after the timeout is paused once")
    func lateStart() {
        var h = Harness.stagingWithoutHold()
        _ = h.send(.musicStartTimedOut(spotifyID: "t1"), after: 10)
        #expect(h.send(music(.playing)) == [.pauseMusic])
        #expect(h.send(music(.playing)).isEmpty)
        guard case .error = h.engine.status else { Issue.record("expected error status"); return }
    }

    @Test("after a timeout, other Music events are left alone")
    func lateStartOtherEvents() {
        var h = Harness.staging()
        _ = h.send(.musicStartTimedOut(spotifyID: "t1"), after: 10)
        #expect(h.send(music(.playing, hexB)).isEmpty)
        #expect(h.send(music(.paused)).isEmpty)
    }

    @Test("a failed resolve has no late start to stop")
    func noLateStartAfterFailure() {
        var h = Harness.resolving()
        _ = h.send(.unmatched(spotifyID: "t1"))
        #expect(h.send(music(.playing)).isEmpty)
    }

    // Teardown while staging
    @Test("tearing down between the play request and Music's confirmation pauses Music")
    func teardownWhileStaging() {
        var disabled = Harness.stagingWithoutHold()
        #expect(disabled.send(.disabled) == [.pauseMusic])
        var connect = Harness.stagingWithoutHold()
        #expect(connect.spotify(output: false) == [.pauseMusic])
        var blocked = Harness.stagingWithoutHold()
        #expect(blocked.send(.permission(.appleMusicAccess)) == [.pauseMusic])
        var stopped = Harness.stagingWithoutHold()
        #expect(stopped.spotify(.stopped) == [.pauseMusic])
    }

    @Test("tearing down after a start timeout pauses Music in case it starts late")
    func teardownAfterTimeout() {
        var h = Harness.staging()
        _ = h.send(.musicStartTimedOut(spotifyID: "t1"), after: 10)
        #expect(h.send(.disabled) == [.pauseMusic])
        var failed = Harness.resolving()
        _ = failed.send(.unmatched(spotifyID: "t1"))
        #expect(failed.send(.disabled).isEmpty)
    }

    @Test("a new track while staging pauses the song that was requested")
    func newTrackWhileStaging() {
        var h = Harness.staging()
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0) == [
                .pauseMusic, .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        #expect(h.send(music(.playing)).isEmpty)
    }

    // Coordinator-facing state
    @Test("the engine reports the current and mirrored track")
    func exposesState() {
        var h = Harness.mirroring()
        #expect(h.engine.currentTrackID == "t1")
        #expect(h.engine.mirroredPersistentIDHex == hexA)
        _ = h.spotify(output: false)
        #expect(h.engine.currentTrackID == "t1")
        #expect(h.engine.mirroredPersistentIDHex == nil)
    }
}
