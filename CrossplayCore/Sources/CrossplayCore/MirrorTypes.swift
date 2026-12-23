/// Why the mirror cannot run until the user acts.
public enum BlockedReason: Sendable, Equatable {
    case appleMusicAccess
    case automation(bundleID: String)
    /// Spotify's automation was refused while Crossplay held Spotify paused, so it could not resume it.
    case spotifyLeftPaused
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
    /// The song is being added to the Apple Music library, which can take several seconds.
    case addingToLibrary
    case staging
    case playingInMusic
    case unmatched
    /// Music.app did not start the song in time, or stopped partway through it, so Spotify plays it.
    case playingInSpotify(reason: String)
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
    /// The hold on Spotify for this track ran to its limit.
    case holdTimedOut(spotifyID: String)
    /// Staging started adding this track to the library.
    case addingToLibrary(spotifyID: String)
    /// Spotify could not be paused for the hold on this track.
    case holdFailed(spotifyID: String)
    /// A read of Music.app's player position, to check it against Spotify's.
    case musicPosition(Double)
    /// Music.app was read as stopped, or not running, while it should be playing this track.
    case musicStopped(spotifyID: String)
    /// Music.app has had the time it needs to finish the old song before this track starts.
    case tailEnded(spotifyID: String)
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
    /// Pause Spotify so the song can start in Music.app first.
    case holdSpotify
    /// Set Spotify to this position, then play it.
    case releaseSpotify(at: Double)
    case forwardToSpotify(SpotifyCommand)
    case startMusicTimeout(spotifyID: String, seconds: Double)
    case startHoldTimeout(spotifyID: String, seconds: Double)
    /// Read Music.app's state after this delay, and report `musicStopped` if it is still stopped.
    case checkMusicStopped(spotifyID: String, afterSeconds: Double)
    /// Let Music.app finish the old song `persistentIDHex`, then report `tailEnded` for `spotifyID`;
    /// `maxSeconds` caps the wait.
    case startTail(spotifyID: String, persistentIDHex: String, maxSeconds: Double)
}
