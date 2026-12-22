/// Why the mirror cannot run until the user acts.
public enum BlockedReason: Sendable, Equatable {
    case appleMusicAccess
    case automation(bundleID: String)
}

public enum SpotifyCommand: Sendable, Equatable {
    case play, pause, next, previous
}

/// Which way Music.app moved when it changed to another track, from the tracks' order in its library.
public enum SkipDirection: Sendable, Equatable {
    case forward, backward, unknown
}

public enum MirrorStatus: Sendable, Equatable {
    case off
    case waitingForSpotify
    case matching
    case staging
    case playingInMusic
    case unmatched
    case spotifyConnect
    case error(String)
    case blocked(BlockedReason)
}

public enum MirrorEvent: Sendable, Equatable {
    case enabled
    case disabled
    case spotify(SpotifyPlayback)
    case matched(spotifyID: String, MusicTrackRef)
    case unmatched(spotifyID: String)
    case failed(spotifyID: String, reason: String)
    /// `spotifyPositionSeconds` is a fresh read of Spotify's position for the mirrored track, taken when
    /// Music.app reported; nil when unavailable or Spotify has moved to another track. `direction`
    /// is read only when Music.app moved to a track other than the mirrored one.
    case music(
        state: PlaybackState, persistentIDHex: String?, spotifyPositionSeconds: Double?,
        direction: SkipDirection = .unknown)
    case musicStartTimedOut(spotifyID: String)
    /// A volume restore did not happen (Spotify plays to another device, or the read-back failed), so
    /// the volume is still muted and the next restore point must try again.
    case spotifyVolumeRestoreDeferred
    case permission(BlockedReason)
}

public enum MirrorAction: Sendable, Equatable {
    case resolve(SpotifyTrack)
    case playMusic(MusicTrackRef, from: Double)
    case setMusicPosition(Double)
    case pauseMusic
    case resumeMusic
    case muteSpotify
    case restoreSpotifyVolume
    case forwardToSpotify(SpotifyCommand)
    case startMusicTimeout(spotifyID: String, seconds: Double)
}
