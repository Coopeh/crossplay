import Foundation
@testable import CrossplayCore

let t0 = Date(timeIntervalSince1970: 1_000_000)
let hexA = "000000000000AAAA"
let hexB = "000000000000BBBB"

func makeTrack(_ id: String = "t1", duration: Double = 200) -> SpotifyTrack {
    SpotifyTrack(id: id, title: "Song \(id)", artist: "Artist", album: "Album", durationSeconds: duration)
}

func makeRef(_ hex: String = hexA, duration: Double = 200) -> MusicTrackRef {
    MusicTrackRef(persistentIDHex: hex, durationSeconds: duration)
}

func playback(
    _ state: PlaybackState = .playing, track: SpotifyTrack? = makeTrack(), position: Double = 30,
    output: Bool = true, at: Date = t0
) -> SpotifyPlayback {
    SpotifyPlayback(
        state: state, track: state == .stopped ? nil : track, positionSeconds: position,
        outputActive: output, capturedAt: at)
}

/// Drives an engine with a controllable clock.
struct Harness {
    var engine = MirrorEngine()
    var now = t0

    @discardableResult
    mutating func send(_ event: MirrorEvent, after seconds: Double = 0) -> [MirrorAction] {
        now = now.addingTimeInterval(seconds)
        return engine.handle(event, at: now)
    }

    mutating func spotify(
        _ state: PlaybackState = .playing, track: SpotifyTrack? = makeTrack(), position: Double = 30,
        output: Bool = true, after seconds: Double = 0
    ) -> [MirrorAction] {
        now = now.addingTimeInterval(seconds)
        return send(.spotify(playback(state, track: track, position: position, output: output, at: now)))
    }

    /// Enabled and resolving "t1" with Spotify playing at 30 s and held (paused) for the clean start.
    static func resolving() -> Harness {
        var h = Harness()
        _ = h.spotify()
        h.send(.enabled)
        return h
    }

    /// Resolving "t1" with Spotify still playing because the hold could not pause it: the cut-over rules apply.
    static func resolvingWithoutHold() -> Harness {
        var h = resolving()
        h.send(.holdFailed(spotifyID: "t1"))
        return h
    }

    /// Matched without a hold and waiting for Music.app to confirm, with the Music start clock running.
    static func stagingWithoutHold() -> Harness {
        var h = resolvingWithoutHold()
        h.send(.matched(spotifyID: "t1", makeRef()))
        return h
    }

    /// Matched under the hold and waiting for Music.app to confirm.
    static func staging() -> Harness {
        var h = resolving()
        h.send(.matched(spotifyID: "t1", makeRef()))
        return h
    }

    /// Mirroring "t1" in Music.app, Spotify muted and released, expecting Music to be playing. Spotify's
    /// first playing snapshot after the release has been read.
    static func mirroring() -> Harness {
        var h = staging()
        h.send(.music(state: .playing, persistentIDHex: hexA, spotifyPositionSeconds: 32))
        _ = h.spotify()
        return h
    }
}
