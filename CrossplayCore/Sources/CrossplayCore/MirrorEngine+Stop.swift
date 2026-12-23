import Foundation

/// Music.app can stop in the middle of a song it reported playing (a copy it turns out it cannot play,
/// or the app quitting). Spotify is muted by then, so the song would go on in silence.
extension MirrorEngine {
    /// How long Music.app gets to carry on after a stop, because it can report one in passing.
    public static let stopGraceSeconds = 1.5
    static let musicStoppedStatus = MirrorStatus.playingInSpotify(reason: "Music stopped playing the song")

    /// Music.app was read as stopped while it should be playing this track: let Spotify be heard.
    mutating func handleMusicStopped(_ id: String, at now: Date) -> [MirrorAction] {
        guard case .mirroring(let mirrored) = stage, mirrored.expectedPlaying, current?.id == id,
            hold == nil, tail == nil,
            let spotify, spotify.state == .playing, spotify.outputActive,
            spotify.estimatedPosition(at: now) < mirrored.ref.durationSeconds - Self.endTolerance
        else { return [] }
        // Should Music.app start the song again by itself, it is paused rather than heard over Spotify.
        stage = .failed(lateStart: mirrored.ref)
        status = Self.musicStoppedStatus
        return restoreIfMuted()
    }
}
