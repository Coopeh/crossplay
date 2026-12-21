import Testing
@testable import CrossplayCore

@Suite("MirrorEngine: Connect follows the track without playing")
struct MirrorEngineConnectTests {
    private func startTimeout(_ id: String = "t1") -> MirrorAction {
        .startMusicTimeout(spotifyID: id, seconds: MirrorEngine.startTimeoutSeconds)
    }

    @Test("Connect while mirroring pauses Music, keeps the match ready, and the return starts at once")
    func mirroringToConnectAndBack() {
        var h = Harness.mirroring()
        #expect(h.spotify(output: false, after: 1) == [.pauseMusic, .restoreSpotifyVolume])
        #expect(h.engine.status == .spotifyConnect)
        #expect(h.engine.stage == .ready(makeRef()))
        #expect(h.send(.spotifyVolumeRestoreDeferred).isEmpty)
        #expect(
            h.spotify(position: 40, output: true, after: 2) == [
                .restoreSpotifyVolume, .playMusic(makeRef(), from: 40), startTimeout(),
            ])
        #expect(h.engine.status == .staging)
        #expect(
            h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 41), after: 1)
                == [.setMusicPosition(41), .muteSpotify])
        #expect(h.engine.status == .playingInMusic)
    }

    @Test("a track change on Connect resolves without playing, and the return plays the new match")
    func trackChangeOnConnect() {
        var h = Harness.mirroring()
        _ = h.spotify(output: false, after: 1)
        let next = makeTrack("t2")
        #expect(h.spotify(track: next, position: 0, output: false, after: 5) == [.resolve(next)])
        #expect(h.engine.status == .spotifyConnect)
        let ref = makeRef(hexB)
        #expect(h.send(.matched(spotifyID: "t2", ref)).isEmpty)
        #expect(h.engine.status == .spotifyConnect)
        #expect(
            h.spotify(track: next, position: 3, output: true, after: 3) == [
                .playMusic(ref, from: 3), startTimeout("t2"),
            ])
    }

    @Test("a match arriving while Spotify plays to Connect does not play")
    func matchOnConnect() {
        var h = Harness.resolving()
        #expect(h.spotify(output: false, after: 1).isEmpty)
        #expect(h.engine.status == .spotifyConnect)
        #expect(h.send(.matched(spotifyID: "t1", makeRef())).isEmpty)
        #expect(h.engine.status == .spotifyConnect)
        #expect(h.engine.stage == .ready(makeRef()))
    }

    @Test("Connect while staging pauses Music and keeps the match ready")
    func stagingToConnect() {
        var h = Harness.staging()
        #expect(h.spotify(output: false, after: 1) == [.pauseMusic])
        #expect(h.engine.stage == .ready(makeRef()))
        #expect(h.engine.status == .spotifyConnect)
    }

    @Test("an unmatched song on Connect shows unmatched and stays silent")
    func unmatchedOnConnect() {
        var h = Harness.resolving()
        _ = h.spotify(output: false, after: 1)
        #expect(h.send(.unmatched(spotifyID: "t1")).isEmpty)
        #expect(h.engine.status == .unmatched)
        #expect(h.spotify(output: false, after: 1).isEmpty)
        #expect(h.engine.status == .unmatched)
    }

    @Test("a stop followed by the same track playing on the Mac resolves and then plays")
    func stopThenReturn() {
        var h = Harness.mirroring()
        #expect(h.spotify(.stopped, after: 1) == [.pauseMusic])
        #expect(h.spotify(position: 40, after: 2) == [.restoreSpotifyVolume, .resolve(makeTrack())])
        #expect(
            h.send(.matched(spotifyID: "t1", makeRef())) == [
                .playMusic(makeRef(), from: 40), startTimeout(),
            ])
    }

    @Test("a deferral while the mirror is off changes nothing")
    func deferredWhileDisabled() {
        var h = Harness()
        let before = h.engine
        #expect(h.send(.spotifyVolumeRestoreDeferred).isEmpty)
        #expect(h.engine == before)
        // A later enable must not restore a volume Crossplay never muted.
        _ = h.spotify()
        #expect(h.send(.enabled) == [.resolve(makeTrack())])
    }
}
