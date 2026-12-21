import Foundation

/// Decides what to do for each event. A value type with no side effects and no clock of its own:
/// the caller supplies `now`, performs the returned actions, and feeds their results back as events.
public struct MirrorEngine: Sendable, Equatable {
    public static let startTimeoutSeconds = 10.0
    /// Within this many seconds of the end of the mirrored track, Music.app stopping means it ended.
    static let endTolerance = 3.0
    /// A Spotify position this many seconds off the extrapolated one is a seek, not clock drift.
    static let seekTolerance = 3.0
    /// How long Music.app has to echo a command before the echo is no longer expected.
    static let echoWindow = 2.0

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
    }

    enum Stage: Equatable {
        case idle
        case resolving
        /// Matched while Spotify is not playing; starts when it resumes.
        case ready(MusicTrackRef)
        /// Asked Music.app to play; waiting for it to report the expected track.
        case staging(MusicTrackRef)
        case mirroring(Mirrored)
        /// Resolve failed or Music.app did not start: Spotify stays audible until the next track.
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

    public init() {}

    public var isMirroring: Bool {
        if case .mirroring = stage { return true }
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
        let actions = pauseIfMirroring(at: now) + restoreIfMuted()
        enabled = false
        blocked = false
        resetSession()
        status = .off
        return actions
    }

    private mutating func block(_ reason: BlockedReason, at now: Date) -> [MirrorAction] {
        guard enabled else { return [] }
        let actions = pauseIfMirroring(at: now) + restoreIfMuted()
        blocked = true
        resetSession()
        status = .blocked(reason)
        return actions
    }

    // MARK: Shared helpers

    mutating func resetSession() {
        stage = .idle
        current = nil
    }

    /// Stops Music.app when it plays, or has been asked to play, a mirrored track, leaving the mirror state to the caller.
    mutating func pauseIfMirroring(at now: Date) -> [MirrorAction] {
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

    mutating func startStaging(_ ref: MusicTrackRef, trackID: String, at now: Date) -> [MirrorAction] {
        stage = .staging(ref)
        status = .staging
        let position = spotify?.estimatedPosition(at: now) ?? 0
        return [
            .playMusic(ref, from: position),
            .startMusicTimeout(spotifyID: trackID, seconds: Self.startTimeoutSeconds),
        ]
    }

    // MARK: Results

    private mutating func handleMatched(_ id: String, _ ref: MusicTrackRef, at now: Date) -> [MirrorAction] {
        guard case .resolving = stage, let current, current.id == id else { return [] }
        // Music.app starts only while Spotify plays on this Mac; on Connect or paused the match waits.
        guard let spotify, spotify.state == .playing, spotify.outputActive else {
            stage = .ready(ref)
            status = spotify?.state == .playing ? .spotifyConnect : .waitingForSpotify
            return []
        }
        return startStaging(ref, trackID: id, at: now)
    }

    private mutating func handleFailure(_ id: String, status newStatus: MirrorStatus) -> [MirrorAction] {
        guard case .resolving = stage, current?.id == id else { return [] }
        stage = .failed(lateStart: nil)
        status = newStatus
        return []
    }

    private mutating func handleTimeout(_ id: String) -> [MirrorAction] {
        guard case .staging(let ref) = stage, current?.id == id else { return [] }
        stage = .failed(lateStart: ref)
        status = .error("Music did not start playing the song")
        return []
    }
}
