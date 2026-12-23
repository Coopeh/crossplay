import Testing
@testable import CrossplayCore

@Suite("MirrorEngine: Music.app stopping mid-song")
struct MirrorEngineStopTests {
    private let check = MirrorAction.checkMusicStopped(
        spotifyID: "t1", afterSeconds: MirrorEngine.stopGraceSeconds)

    @Test("a stop mid-song asks for a check and changes nothing yet", arguments: [50.0, nil])
    func stopAsksForCheck(position: Double?) {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: position)) == [check])
        #expect(h.engine.status == .playingInMusic)
    }

    @Test("Music carrying on after a stop keeps the mirror and sends Spotify nothing")
    func stopRecovers() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: 31)) == [check])
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 32), after: 1).isEmpty)
        #expect(h.engine.isMirroring)
        #expect(h.engine.status == .playingInMusic)
    }

    @Test("Music still stopped at the check makes Spotify audible and says why")
    func stillStopped() {
        var h = Harness.mirroring()
        _ = h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: 31))
        #expect(h.send(.musicStopped(spotifyID: "t1"), after: 1.5) == [.restoreSpotifyVolume])
        #expect(h.engine.status == .playingInSpotify(reason: "Music stopped playing the song"))
        #expect(!h.engine.isMirroring)
        #expect(h.send(.musicStopped(spotifyID: "t1")).isEmpty)
    }

    @Test("Music failing to resume makes Spotify audible, even while the resume's echo is awaited")
    func stoppedAfterResume() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        #expect(h.spotify(.playing, position: 60) == [.resumeMusic])
        #expect(h.send(.musicStopped(spotifyID: "t1"), after: 0.5) == [.restoreSpotifyVolume])
    }

    @Test("Music starting the song again after Spotify took over is paused")
    func lateRestart() {
        var h = Harness.mirroring()
        _ = h.send(.musicStopped(spotifyID: "t1"))
        #expect(h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 40)) == [.pauseMusic])
    }

    @Test("the next track mirrors normally after a stop")
    func nextTrack() {
        var h = Harness.mirroring()
        _ = h.send(.musicStopped(spotifyID: "t1"))
        let next = makeTrack("t2")
        let actions = h.spotify(track: next, position: 0)
        #expect(actions.contains(.holdSpotify))
        #expect(actions.contains(.resolve(next)))
        #expect(h.engine.status == .matching)
    }

    @Test("Music's version ending early is not a failure")
    func naturalEnd() {
        var h = Harness.mirroring()
        #expect(h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: 198)).isEmpty)
        #expect(h.send(.musicStopped(spotifyID: "t1")).isEmpty)

        // The stop event was missed: Spotify's own position shows the song is over.
        var missed = Harness.mirroring()
        _ = missed.spotify(position: 198)
        #expect(missed.send(.musicStopped(spotifyID: "t1")).isEmpty)
        #expect(missed.engine.status == .playingInMusic)
    }

    @Test("a stop while Spotify is paused changes nothing")
    func whilePaused() {
        var h = Harness.mirroring()
        _ = h.spotify(.paused, position: 60)
        #expect(h.send(.music(state: .stopped, persistentIDHex: nil, spotifyPositionSeconds: 60), after: 3).isEmpty)
        #expect(h.send(.musicStopped(spotifyID: "t1")).isEmpty)
        #expect(h.engine.isMirroring)
    }

    @Test("a check for a song Spotify has left is ignored")
    func otherTrack() {
        var h = Harness.mirroring()
        #expect(h.send(.musicStopped(spotifyID: "t0")).isEmpty)
        #expect(h.engine.isMirroring)
    }
}
