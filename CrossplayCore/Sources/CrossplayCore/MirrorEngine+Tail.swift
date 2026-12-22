import Foundation

/// The song tail: when Spotify reaches the next track at a natural end it is about a second ahead of
/// Music.app, so Music.app keeps playing the old song until it ends, then the new song starts.
extension MirrorEngine {
    /// The hex of the mirrored song when Spotify has just moved on from it at its natural end.
    func naturalEndHex(previous: SpotifyPlayback?, playback: SpotifyPlayback) -> String? {
        guard case .mirroring(let mirrored) = stage, mirrored.expectedPlaying,
            let previous, previous.state == .playing,
            let old = previous.track, old.id == current?.id
        else { return nil }
        let position = previous.estimatedPosition(at: playback.capturedAt)
        return position >= old.durationSeconds - Self.naturalEndMargin ? mirrored.ref.persistentIDHex : nil
    }

    /// Starts the hold for `track` but leaves Music.app playing the old song `hex` until the tail ends.
    mutating func startTail(
        _ track: SpotifyTrack, after hex: String, from playback: SpotifyPlayback, at now: Date
    ) -> [MirrorAction] {
        _ = beginHold(track.id, from: playback, at: now)
        tail = Tail(hex: hex, spotifyID: track.id)
        current = track
        stage = .resolving
        status = .matching
        return [
            .holdSpotify,
            .startHoldTimeout(spotifyID: track.id, seconds: Self.maxHoldSeconds),
            .resolve(track),
            .startTail(spotifyID: track.id, persistentIDHex: hex, maxSeconds: Self.maxTailSeconds),
        ]
    }

    /// Music.app has finished the old song (or must stop it): start the new one if its match is ready.
    /// Otherwise Music.app is paused, since it is still on the old song's last moments or has moved on to
    /// the next library track by itself; the later match starts through the hold path.
    mutating func endTail(_ id: String) -> [MirrorAction] {
        guard tail?.spotifyID == id else { return [] }
        tail = nil
        guard case .ready(let ref) = stage, let hold, hold.spotifyID == id, current?.id == id else {
            return [.pauseMusic]
        }
        return startStaging(ref, trackID: id, from: hold.position, withTimeout: false)
    }

    /// A Music.app event while the tail runs: the old song stopping or another song starting ends it.
    mutating func musicDuringTail(_ tail: Tail, _ state: PlaybackState, _ hex: String?) -> [MirrorAction] {
        if state == .playing, hex == tail.hex { return [] }
        return endTail(tail.spotifyID)
    }
}
