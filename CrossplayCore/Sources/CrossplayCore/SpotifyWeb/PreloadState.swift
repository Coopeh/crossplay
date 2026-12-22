/// What a preloader decides from: whether the mirror is on, the foreground's state, which song is
/// current and since when, and which preloads a foreground resolve is waiting for.
public struct PreloadState: Sendable, Equatable {
    public enum AddDecision: Sendable, Equatable {
        case add
        /// The current song has not yet played long enough; ask again after this long.
        case wait(Duration)
        /// The current song is paused short of the delay; ask again when it plays.
        case suspended
        case refuse
    }

    public private(set) var enabled = false
    public private(set) var foregroundBusy = false
    public private(set) var currentID: String?
    /// Whether Spotify is playing, and how long the current song has played: the time before the last
    /// pause, plus the time since it last started playing.
    public private(set) var playing = false
    private var playedBefore = Duration.zero
    private var playingSince: ContinuousClock.Instant?
    public private(set) var promoted: Set<String> = []

    public init() {}

    /// Turning it off forgets the current song and every promotion.
    public mutating func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if !enabled { (currentID, promoted, playedBefore, playingSince) = (nil, [], .zero, nil) }
    }

    /// Whether Spotify is playing now. Only playing time counts toward the heard delay. Returns whether
    /// anything changed.
    @discardableResult
    public mutating func setPlaying(_ playing: Bool, at instant: ContinuousClock.Instant) -> Bool {
        guard playing != self.playing else { return false }
        self.playing = playing
        if playing {
            if currentID != nil { playingSince = instant }
        } else if let since = playingSince {
            playedBefore += instant - since
            playingSince = nil
        }
        return true
    }

    public mutating func setForegroundBusy(_ busy: Bool) {
        foregroundBusy = busy
    }

    /// A promotion lasts while its song is current, so every other id is dropped.
    public mutating func trackChanged(currentID: String?, at instant: ContinuousClock.Instant) {
        self.currentID = currentID
        playedBefore = .zero
        playingSince = playing && currentID != nil ? instant : nil
        promoted = promoted.filter { $0 == currentID }
    }

    /// Promotes a preload a foreground resolve waits for. Only the current song can be promoted.
    @discardableResult
    public mutating func promote(_ id: String) -> Bool {
        guard currentID == id else { return false }
        promoted.insert(id)
        return true
    }

    public mutating func clearPromotion(_ id: String) {
        promoted.remove(id)
    }

    public func isPromoted(_ id: String) -> Bool {
        currentID == id && promoted.contains(id)
    }

    /// Whether a preload for `id` may send an Apple Event: the foreground is idle, or the preload is
    /// promoted.
    public func gateOpen(for id: String, foregroundTokensHeld: Bool) -> Bool {
        !(foregroundBusy || foregroundTokensHeld) || isPromoted(id)
    }

    /// Whether song `id` may be added to the library now. The song wanted right now may. Otherwise the
    /// latest current song must have played `heardDelay` (paused time does not count), so a song skipped at once adds nothing, and
    /// with nothing playing nothing is added.
    public func addDecision(for id: String, now: ContinuousClock.Instant, heardDelay: Duration) -> AddDecision {
        guard enabled else { return .refuse }
        if currentID == id { return .add }
        guard currentID != nil else { return .refuse }
        let played = playedBefore + (playingSince.map { now - $0 } ?? .zero)
        let remaining = heardDelay - played
        if remaining <= .zero { return .add }
        return playingSince == nil ? .suspended : .wait(remaining)
    }
}

/// Where each planned preload is, so every song is matched before any song is staged, and staging
/// runs one song at a time in queue order.
public struct PreloadSchedule: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case matching, matched, staging
    }

    private var order: [String] = []
    private var phases: [String: Phase] = [:]

    public init() {}

    public func phase(of id: String) -> Phase? { phases[id] }

    public mutating func add(_ id: String) {
        guard phases[id] == nil else { return }
        order.append(id)
        phases[id] = .matching
    }

    /// The song needs adding to the library, so it waits for its staging turn.
    public mutating func matched(_ id: String) {
        if phases[id] != nil { phases[id] = .matched }
    }

    public mutating func beginStaging(_ id: String) {
        if phases[id] != nil { phases[id] = .staging }
    }

    /// Ready, unmatched, failed or cancelled: the song no longer holds anything up.
    public mutating func finish(_ id: String) {
        order.removeAll { $0 == id }
        phases[id] = nil
    }

    /// True for the first matched song, once no song is matching and none is staging.
    public func mayStage(_ id: String) -> Bool {
        guard phases[id] == .matched else { return false }
        if phases.values.contains(where: { $0 == .matching || $0 == .staging }) { return false }
        return order.first { phases[$0] == .matched } == id
    }
}

/// Songs whose preload ended without a match or with an error, so a queue read does not plan them
/// again every 15 seconds. An entry lasts `delay`, or until its song leaves the queue window.
public struct PreloadBackoff: Sendable, Equatable {
    public static let delay = Duration.seconds(120)

    private var failedAt: [String: ContinuousClock.Instant] = [:]

    public init() {}

    public mutating func record(_ id: String, at instant: ContinuousClock.Instant) {
        failedAt[id] = instant
    }

    /// The ids still backed off at `now`. Entries past `delay`, or outside `window`, are dropped.
    public mutating func blocked(
        now: ContinuousClock.Instant, window: Set<String>, delay: Duration = PreloadBackoff.delay
    ) -> Set<String> {
        failedAt = failedAt.filter { window.contains($0.key) && now - $0.value < delay }
        return Set(failedAt.keys)
    }
}
