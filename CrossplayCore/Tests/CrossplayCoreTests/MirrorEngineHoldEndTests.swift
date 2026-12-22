import Testing
@testable import CrossplayCore

private let timeoutReason = MirrorStatus.playingInSpotify(reason: "Apple Music is still adding the song")

/// Every way a hold ends while Spotify may still be paused by Crossplay releases Spotify.
@Suite("MirrorEngine: how a hold ends")
struct MirrorEngineHoldEndTests {
    // MARK: Giving up

    @Test("a hold timeout releases Spotify, shows playing in Spotify, and ignores the late match")
    func holdTimeout() {
        var h = holding()
        #expect(h.send(.holdTimedOut(spotifyID: "t1"), after: 10) == [.releaseSpotify(at: 30)])
        #expect(h.engine.status == timeoutReason)
        #expect(h.engine.hold == nil)
        #expect(h.send(.matched(spotifyID: "t1", makeRef()), after: 5).isEmpty)
        #expect(h.engine.status == timeoutReason)
        // Spotify playing again after the release changes nothing.
        #expect(h.spotify(position: 40, after: 1).isEmpty)
        #expect(h.engine.status == timeoutReason)
    }

    @Test("a hold timeout restores a volume that was muted for the previous song")
    func holdTimeoutRestoresVolume() {
        var h = Harness.mirroring()
        let next = makeTrack("t2")
        _ = h.spotify(track: next, position: 0, after: 1)
        #expect(
            h.send(.holdTimedOut(spotifyID: "t2"), after: 10) == [.restoreSpotifyVolume, .releaseSpotify(at: 0)])
    }

    @Test("a hold timeout while staging pauses Music and stops a late start")
    func holdTimeoutWhileStaging() {
        var h = holding()
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        #expect(h.send(.holdTimedOut(spotifyID: "t1"), after: 10) == [.pauseMusic, .releaseSpotify(at: 30)])
        #expect(h.engine.status == timeoutReason)
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 40)) == [.pauseMusic])
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 40)).isEmpty)
    }

    @Test("the Music start timeout while held gives up the same way")
    func musicTimeoutWhileHeld() {
        var h = holding()
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        #expect(h.send(.musicStartTimedOut(spotifyID: "t1"), after: 10) == [.pauseMusic, .releaseSpotify(at: 30)])
        #expect(h.engine.status == timeoutReason)
    }

    @Test("unmatched while held releases Spotify and shows unmatched")
    func unmatchedWhileHeld() {
        var h = holding()
        #expect(h.send(.unmatched(spotifyID: "t1")) == [.releaseSpotify(at: 30)])
        #expect(h.engine.status == .unmatched)
        #expect(h.engine.hold == nil)
    }

    @Test("a failed resolve while held releases Spotify and shows the error")
    func failedWhileHeld() {
        var h = holding()
        #expect(h.send(.failed(spotifyID: "t1", reason: "offline")) == [.releaseSpotify(at: 30)])
        #expect(h.engine.status == .error("offline"))
    }

    @Test("a hold timeout after Music confirmed, or for another song, does nothing")
    func staleHoldTimeout() {
        var h = holding()
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        #expect(h.send(.holdTimedOut(spotifyID: "other")).isEmpty)
        _ = h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 31))
        #expect(h.send(.holdTimedOut(spotifyID: "t1")).isEmpty)
        #expect(h.engine.status == .playingInMusic)
    }

    // MARK: Turning the mirror off

    @Test("disabling while held releases Spotify", arguments: [false, true])
    func disableWhileHeld(staging: Bool) {
        var h = holding()
        if staging { _ = h.send(.matched(spotifyID: "t1", makeRef())) }
        let expected: [MirrorAction] = staging ? [.pauseMusic, .releaseSpotify(at: 30)] : [.releaseSpotify(at: 30)]
        #expect(h.send(.disabled) == expected)
        #expect(h.engine.status == .off)
        #expect(h.engine.hold == nil)
    }

    @Test("a block while held releases Spotify, restoring a muted volume first")
    func blockWhileHeld() {
        var h = Harness.mirroring()
        _ = h.spotify(track: makeTrack("t2"), position: 0, after: 1)
        let music = BlockedReason.automation(bundleID: "com.apple.Music")
        #expect(h.send(.permission(music)) == [.restoreSpotifyVolume, .releaseSpotify(at: 0)])
        #expect(h.engine.status == .blocked(music))
    }

    @Test("a refusal of Spotify's automation while held says Spotify was left paused")
    func spotifyAutomationBlockedWhileHeld() {
        var h = holding()
        #expect(h.send(.permission(.automation(bundleID: "com.spotify.client"))) == [.releaseSpotify(at: 30)])
        #expect(h.engine.status == .blocked(.spotifyLeftPaused))
    }

    @Test("a refusal of Spotify's automation with no hold is an ordinary block")
    func spotifyAutomationBlockedNoHold() {
        var h = Harness.mirroring()
        let reason = BlockedReason.automation(bundleID: "com.spotify.client")
        _ = h.send(.permission(reason))
        #expect(h.engine.status == .blocked(reason))
    }

    // MARK: Pause failed

    @Test("a failed hold carries on without one: the match starts Music with the usual clock")
    func holdFailed() {
        var h = holding()
        #expect(h.send(.holdFailed(spotifyID: "t1")).isEmpty)
        #expect(h.engine.hold == nil)
        #expect(
            h.send(.matched(spotifyID: "t1", makeRef()), after: 2) == [
                .playMusic(makeRef(), from: 32),
                .startMusicTimeout(spotifyID: "t1", seconds: MirrorEngine.startTimeoutSeconds),
            ])
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 33))
                == [.setMusicPosition(33), .muteSpotify])
    }

    @Test("a hold that fails while staging gives the staging its start clock and restores a muted volume")
    func holdFailedWhileStaging() {
        var h = Harness.mirroring()
        let next = makeTrack("t2")
        _ = h.spotify(track: next, position: 0, after: 1)
        _ = h.send(.matched(spotifyID: "t2", makeRef(hexB)))
        #expect(
            h.send(.holdFailed(spotifyID: "t2")) == [
                .restoreSpotifyVolume,
                .startMusicTimeout(spotifyID: "t2", seconds: MirrorEngine.startTimeoutSeconds),
            ])
    }

    @Test("a failed hold for another song is ignored")
    func staleHoldFailed() {
        var h = holding()
        #expect(h.send(.holdFailed(spotifyID: "old")).isEmpty)
        #expect(h.engine.hold != nil)
    }

    // MARK: Adding to the library

    @Test("adding to the library shows its status for the current song only")
    func addingToLibrary() {
        var h = holding()
        #expect(h.send(.addingToLibrary(spotifyID: "old")).isEmpty)
        #expect(h.engine.status == .matching)
        #expect(h.send(.addingToLibrary(spotifyID: "t1")).isEmpty)
        #expect(h.engine.status == .addingToLibrary)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())) == [.playMusic(makeRef(), from: 30)])
        #expect(h.engine.status == .staging)
    }

    // MARK: The release echo

    private func released() -> Harness {
        var h = holding()
        _ = h.send(.matched(spotifyID: "t1", makeRef()))
        _ = h.spotify(.paused, after: 0.25)
        _ = h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 30), after: 0.25)
        return h
    }

    @Test("a paused snapshot right after the release is a stale read and is ignored")
    func stalePausedAfterRelease() {
        var h = released()
        #expect(h.spotify(.paused, position: 30, after: 0.25).isEmpty)
        #expect(h.engine.isMirroring)
        #expect(h.spotify(position: 30.5, after: 0.25).isEmpty)
    }

    @Test("the first playing snapshot ends the window, so a later pause is the user's")
    func playingEndsWindow() {
        var h = released()
        #expect(h.spotify(position: 30.25, after: 0.25).isEmpty)
        #expect(h.spotify(.paused, position: 31, after: 0.25) == [.pauseMusic])
    }

    @Test("a paused snapshot after the window has expired is the user's pause")
    func windowExpires() {
        var h = released()
        #expect(h.spotify(.paused, position: 40, after: 3) == [.pauseMusic])
    }
}
