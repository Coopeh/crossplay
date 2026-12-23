import Foundation

/// Decides what to do for each event. A value type with no side effects and no clock of its own:
/// the caller supplies `now`, performs the returned actions, and feeds their results back as events.
public struct MirrorEngine: Sendable, Equatable {
    public static let startTimeoutSeconds = 10.0
    /// The longest Spotify stays paused while Music.app starts a song.
    public static let maxHoldSeconds = 10.0
    /// Within this many seconds of the end of the mirrored track, Music.app stopping means it ended.
    static let endTolerance = 3.0
    /// A Spotify position this many seconds off the extrapolated one is a seek, not clock drift.
    static let seekTolerance = 3.0
    /// How long Music.app has to echo a command before the echo is no longer expected.
    static let echoWindow = 2.0
    /// A track that has played less than this long starts from the beginning in Music.app.
    static let cleanStartThreshold = 3.0
    /// The longest Music.app is left to finish a song after Spotify has moved on.
    /// Music.app's version of a song is often a few seconds longer than Spotify's.
    static let maxTailSeconds = 8.0
    /// Spotify reaching the next track this close to the end of the old one is a natural end.
    static let naturalEndMargin = 1.5
    static let spotifyBundleID = "com.spotify.client"

    /// Spotify has reached the next track at a natural end while Music.app finishes the old song.
    struct Tail: Equatable {
        /// The old song Music.app keeps playing.
        let hex: String
        /// The new current track the start waits for.
        let spotifyID: String
    }

    /// A Music.app command whose echo (a `music` event with this state and ID) has not arrived yet.
    struct PendingCommand: Equatable {
        let state: PlaybackState
        let hex: String?
        let at: Date
    }

    struct Mirrored: Equatable {
        let ref: MusicTrackRef
        var expectedPlaying: Bool
        /// Oldest first. While any is unexpired, `music` events are echoes and yield nothing.
        var pending: [PendingCommand] = []
        /// Spotify's position when Music.app was paused for a mirrored pause, to tell on resume whether
        /// Spotify moved while paused.
        var pausedAt: Double?
        /// Until then Crossplay has just released Spotify, so a `paused` snapshot of it is a stale read.
        /// The first `playing` snapshot clears it.
        var releasingUntil: Date?
    }

    /// Crossplay has paused Spotify to start this track in Music.app, and releases it at `position`.
    struct Hold: Equatable {
        /// Where Music.app starts and Spotify resumes; follows a seek made while Spotify is held.
        var position: Double
        let spotifyID: String
        let startedAt: Date
        /// Set by the first `paused` snapshot of the track taken after the hold began. Until then a
        /// `playing` snapshot is a read from before the pause, not the user pressing play.
        var confirmed: Bool
    }

    enum Stage: Equatable {
        case idle
        case resolving
        /// Matched while Spotify is not playing; starts when it resumes.
        case ready(MusicTrackRef)
        /// Asked Music.app to play; waiting for it to report the expected track.
        case staging(MusicTrackRef)
        case mirroring(Mirrored)
        /// Resolve failed, or Music.app did not start or stopped mid-song: Spotify stays audible until the next track.
        /// `lateStart` is the song Crossplay asked Music.app to play, until it is paused if it starts late.
        case failed(lateStart: MusicTrackRef?)
    }

    public internal(set) var status: MirrorStatus = .off
    var enabled = false
    var blocked = false
    var spotify: SpotifyPlayback?
    var current: SpotifyTrack?
    var stage: Stage = .idle
    var spotifyMuted = false
    var hold: Hold?
    var tail: Tail?

    public init() {}

    public var isMirroring: Bool {
        if case .mirroring = stage { return true }
        return false
    }

    /// Whether Crossplay has Spotify paused for a start.
    public var isHolding: Bool { hold != nil }

    /// Whether Music.app has been asked to play the current track and has not confirmed yet.
    public var isStaging: Bool {
        if case .staging = stage { return true }
        return false
    }

    /// The Spotify track being resolved, staged or mirrored; nil when there is none.
    public var currentTrackID: String? { current?.id }

    /// The persistent ID Music.app is mirroring, once confirmed.
    public var mirroredPersistentIDHex: String? {
        if case .mirroring(let mirrored) = stage { return mirrored.ref.persistentIDHex }
        return nil
    }

    var active: Bool { enabled && !blocked }

    public mutating func handle(_ event: MirrorEvent, at now: Date) -> [MirrorAction] {
        switch event {
        case .enabled:
            return enable(at: now)
        case .disabled:
            return disable(at: now)
        case .spotify(let playback):
            return handleSpotify(playback, at: now)
        case .music(let state, let hex, let position, let direction):
            return active ? handleMusic(state, hex, position, direction, at: now) : []
        case .matched(let id, let ref):
            return active ? handleMatched(id, ref, at: now) : []
        case .unmatched(let id):
            return active ? handleFailure(id, status: .unmatched) : []
        case .failed(let id, let reason):
            return active ? handleFailure(id, status: .error(reason)) : []
        case .musicStartTimedOut(let id):
            return active ? handleTimeout(id) : []
        case .holdTimedOut(let id):
            return active ? handleHoldTimeout(id) : []
        case .addingToLibrary(let id):
            return active ? handleAddingToLibrary(id) : []
        case .holdFailed(let id):
            return active ? handleHoldFailed(id) : []
        case .musicPosition(let position):
            return active ? checkDrift(musicPosition: position, at: now) : []
        case .musicStopped(let id):
            return active ? handleMusicStopped(id, at: now) : []
        case .tailEnded(let id):
            return active ? endTail(id) : []
        case .spotifyVolumeRestoreDeferred:
            if enabled { spotifyMuted = true }
            return []
        case .permission(let reason):
            return block(reason, at: now)
        }
    }

    // MARK: Lifecycle

    private mutating func enable(at now: Date) -> [MirrorAction] {
        guard !enabled || blocked else { return [] }
        enabled = true
        blocked = false
        resetSession()
        return evaluate(previous: nil, at: now)
    }

    private mutating func disable(at now: Date) -> [MirrorAction] {
        guard enabled else { return [] }
        let actions = pauseIfMirroring(at: now) + restoreIfMuted() + releaseHold()
        enabled = false
        blocked = false
        resetSession()
        status = .off
        return actions
    }

    private mutating func block(_ reason: BlockedReason, at now: Date) -> [MirrorAction] {
        guard enabled else { return [] }
        // Releasing a hold on Spotify will fail when Spotify's own automation is what was refused.
        let spotifyLeftPaused = hold != nil && reason == .automation(bundleID: Self.spotifyBundleID)
        let actions = pauseIfMirroring(at: now) + restoreIfMuted() + releaseHold()
        blocked = true
        resetSession()
        status = .blocked(spotifyLeftPaused ? .spotifyLeftPaused : reason)
        return actions
    }

    // MARK: Shared helpers

    mutating func resetSession() {
        stage = .idle
        current = nil
        hold = nil
        tail = nil
    }

    /// Stops Music.app when it plays, or has been asked to play, a mirrored track, leaving the mirror state to the caller.
    mutating func pauseIfMirroring(at now: Date) -> [MirrorAction] {
        // Music.app is finishing the old song: whatever stops the mirror stops it too.
        if tail != nil {
            tail = nil
            return [.pauseMusic]
        }
        // Music.app may already be playing a song Crossplay asked for but has not yet confirmed.
        // The same holds after a start timed out, since Music.app may still start the song late.
        if case .staging = stage { return [.pauseMusic] }
        if case .failed(lateStart: .some) = stage { return [.pauseMusic] }
        guard case .mirroring(var mirrored) = stage else { return [] }
        mirrored.expectedPlaying = false
        mirrored.pausedAt = spotify?.estimatedPosition(at: now)
        mirrored.pending.append(.init(state: .paused, hex: mirrored.ref.persistentIDHex, at: now))
        stage = .mirroring(mirrored)
        return [.pauseMusic]
    }

    mutating func restoreIfMuted() -> [MirrorAction] {
        guard spotifyMuted else { return [] }
        spotifyMuted = false
        return [.restoreSpotifyVolume]
    }

    /// Asks Music.app to play `ref` from `position`. Without a hold, Music.app gets the start timeout;
    /// with one, the hold timeout is the only clock.
    mutating func startStaging(
        _ ref: MusicTrackRef, trackID: String, from position: Double, withTimeout: Bool
    ) -> [MirrorAction] {
        stage = .staging(ref)
        status = .staging
        var actions: [MirrorAction] = [.playMusic(ref, from: position)]
        if withTimeout {
            actions.append(.startMusicTimeout(spotifyID: trackID, seconds: Self.startTimeoutSeconds))
        }
        return actions
    }

    // MARK: Results

    private mutating func handleMatched(_ id: String, _ ref: MusicTrackRef, at now: Date) -> [MirrorAction] {
        guard case .resolving = stage, let current, current.id == id else { return [] }
        // Spotify is paused on purpose while held, so the match starts Music.app at the held position.
        if let hold, hold.spotifyID == id {
            // Music.app is still finishing the old song: the match waits for the tail to end.
            if tail != nil {
                stage = .ready(ref)
                status = .staging
                return []
            }
            return startStaging(ref, trackID: id, from: hold.position, withTimeout: false)
        }
        // Music.app starts only while Spotify plays on this Mac; on Connect or paused the match waits.
        guard let spotify, spotify.state == .playing, spotify.outputActive else {
            stage = .ready(ref)
            status = spotify?.state == .playing ? .spotifyConnect : .waitingForSpotify
            return []
        }
        return startStaging(
            ref, trackID: id, from: spotify.estimatedPosition(at: now), withTimeout: true)
    }

    private mutating func handleFailure(_ id: String, status newStatus: MirrorStatus) -> [MirrorAction] {
        guard case .resolving = stage, current?.id == id else { return [] }
        if hold != nil { return giveUpHold(status: newStatus) }
        stage = .failed(lateStart: nil)
        status = newStatus
        return []
    }

    private mutating func handleTimeout(_ id: String) -> [MirrorAction] {
        guard case .staging(let ref) = stage, current?.id == id else { return [] }
        if hold != nil { return giveUpHold(status: Self.holdTimeoutStatus) }
        stage = .failed(lateStart: ref)
        status = .error("Music did not start playing the song")
        return []
    }

    private mutating func handleAddingToLibrary(_ id: String) -> [MirrorAction] {
        guard case .resolving = stage, current?.id == id else { return [] }
        status = .addingToLibrary
        return []
    }
}
