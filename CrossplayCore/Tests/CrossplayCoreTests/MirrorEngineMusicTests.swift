import Testing
@testable import CrossplayCore

@Suite("MirrorEngine: Music.app events")
struct MirrorEngineMusicTests {
    // Rule 4
    @Test("without a hold, Music playing the expected track sets its position, then mutes Spotify")
    func confirmed() {
        var h = Harness.stagingWithoutHold()
        let actions = h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 33))
        #expect(actions == [.setMusicPosition(33), .muteSpotify])
        #expect(h.engine.status == .playingInMusic)
        #expect(h.engine.isMirroring)
    }

    @Test("a missing Spotify position falls back to the estimate")
    func confirmedWithoutPosition() {
        var h = Harness.stagingWithoutHold()
        let actions = h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: nil), after: 5)
        #expect(actions == [.setMusicPosition(35), .muteSpotify])
    }

    @Test("Spotify pausing during staging means Music is paused again once confirmed")
    func confirmedWhileSpotifyPaused() {
        var h = Harness.stagingWithoutHold()
        _ = h.spotify(.paused, position: 31)
        let actions = h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 31))
        #expect(actions == [.setMusicPosition(31), .muteSpotify, .pauseMusic])
        #expect(h.spotify(.playing, position: 31) == [.resumeMusic])
    }

    // Rule 11
    @Test("while awaiting start only playing with the expected ID counts", arguments: [
        (PlaybackState.paused, hexA as String?), (.stopped, hexA), (.playing, hexB), (.paused, hexB),
        (.playing, nil), (.stopped, nil),
    ])
    func awaitingStart(state: PlaybackState, hex: String?) {
        var h = Harness.staging()
        #expect(h.send(.music(state: state, persistentIDHex: hex, spotifyPositionSeconds: 33)).isEmpty)
        #expect(h.engine.status == .staging)
    }

    @Test("a duplicate playing event for the mirrored track is an echo")
    func echoPlaying() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 40)).isEmpty)
    }

    @Test("the echo of Crossplay's own pause yields nothing")
    func echoPaused() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        #expect(h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 60)).isEmpty)
    }

    @Test("the echo of Crossplay's own resume yields nothing")
    func echoResume() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        _ = h.spotify(.playing, position: 60)
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 60)).isEmpty)
    }

    @Test("paused or stopped events for another ID yield nothing while mirroring", arguments: [
        (PlaybackState.paused, hexB as String?), (.stopped, hexB), (.stopped, nil),
    ])
    func otherIDPaused(state: PlaybackState, hex: String?) {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: state, persistentIDHex: hex, spotifyPositionSeconds: 50)).isEmpty)
    }

    @Test("Music events when not mirroring never touch the user's playback", arguments: [
        PlaybackState.playing, .paused, .stopped,
    ])
    func notMirroring(state: PlaybackState) {
        var h = Harness.resolving()
        #expect(h.send(.music(state: state, persistentIDHex: hexB, spotifyPositionSeconds: 50)).isEmpty)
    }

    // Rule 12
    @Test("the user pausing Music mid-track pauses Spotify")
    func userPause() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 50)) == [.forwardToSpotify(.pause)])
        #expect(h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 50)).isEmpty)
    }

    @Test("Music stopping mid-track pauses Spotify too")
    func userStop() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .stopped, persistentIDHex: hexA, spotifyPositionSeconds: 50)) == [.forwardToSpotify(.pause)])
    }

    @Test("Music stopping within 3 seconds of the end is the version ending")
    func versionEnded() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 197)).isEmpty)
        var past = Harness.mirroring()
        #expect(past.send(.music(state: .stopped, persistentIDHex: hexA, spotifyPositionSeconds: 205)).isEmpty)
    }

    @Test("just outside the end tolerance counts as a user pause")
    func justBeforeEnd() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: 196.9)) == [.forwardToSpotify(.pause)])
    }

    @Test("Music pausing with no Spotify position does nothing")
    func pauseWithoutPosition() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .paused, persistentIDHex: hexA, spotifyPositionSeconds: nil)).isEmpty)
    }

    @Test("the user playing Music while Spotify is paused resumes Spotify")
    func userPlay() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        // Once Crossplay's own pause is no longer awaiting its echo.
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 60), after: 3) == [.forwardToSpotify(.play)])
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 60)).isEmpty)
    }

    // Rule 13
    @Test("Music moving to another track mid-song pauses it and skips Spotify")
    func userSkip() {
        var h = Harness.mirroring()
        let actions = h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 50, direction: .forward))
        #expect(actions == [.pauseMusic, .forwardToSpotify(.next)])
    }

    @Test("a repeated event for the other track does not skip twice")
    func skipOnce() {
        var h = Harness.mirroring()
        _ = h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 50, direction: .forward))
        #expect(h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 50, direction: .forward)).isEmpty)
        #expect(h.send(.music(state: .paused, persistentIDHex: hexB, spotifyPositionSeconds: 50)).isEmpty)
    }

    @Test("Music moving on after its version ended only pauses it")
    func versionEndedAdvance() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 199, direction: .forward)) == [.pauseMusic])
        var back = Harness.mirroring()
        #expect(back.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 199, direction: .backward)) == [.pauseMusic])
    }

    @Test("Music moving to another track with no Spotify position only pauses it")
    func advanceWithoutPosition() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: nil, direction: .forward)) == [.pauseMusic])
    }

    @Test("Music playing something with no persistent ID counts as a different track")
    func advanceUnknownID() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .playing, persistentIDHex: nil, spotifyPositionSeconds: 50, direction: .forward)) == [.pauseMusic, .forwardToSpotify(.next)])
    }

    @Test("after Spotify moves on, the next track mirrors normally")
    func afterSkip() {
        var h = Harness.mirroring()
        _ = h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 50, direction: .forward))
        let next = makeTrack("t2")
        #expect(
            h.spotify(track: next, position: 0) == [
                .pauseMusic, .holdSpotify, holdTimeoutAction("t2"), .resolve(next),
            ])
        let ref2 = makeRef(hexB)
        #expect(h.send(.matched(spotifyID: "t2", ref2)) == [.playMusic(ref2, from: 0)])
        #expect(h.send(.music(state: .playing, persistentIDHex: hexB, spotifyPositionSeconds: 1)) == [
            .muteSpotify, .releaseSpotify(at: 0),
        ])
    }
}
