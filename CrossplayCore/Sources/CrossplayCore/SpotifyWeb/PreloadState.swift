/// What a preloader decides from: whether the mirror is on, the foreground's state, which song is
/// current and since when, and which preloads a foreground resolve is waiting for.
public struct PreloadState: Sendable, Equatable {
    public enum AddDecision: Sendable, Equatable {
        case add
        /// The current song has not yet played long enough; ask again after this long.
        case wait(Duration)
        case refuse
    }

    public private(set) var enabled = false
    public private(set) var foregroundBusy = false
    public private(set) var currentID: String?
    public private(set) var changedAt: ContinuousClock.Instant?
    public private(set) var promoted: Set<String> = []

    public init() {}

    /// Turning it off forgets the current song and every promotion.
    public mutating func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if !enabled { (currentID, changedAt, promoted) = (nil, nil, []) }
    }

    public mutating func setForegroundBusy(_ busy: Bool) {
        foregroundBusy = busy
    }

    /// A promotion lasts while its song is current, so every other id is dropped.
    public mutating func trackChanged(currentID: String?, at instant: ContinuousClock.Instant) {
        self.currentID = currentID
        changedAt = instant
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
    /// latest current song must have played `heardDelay`, so a song skipped at once adds nothing, and
    /// with nothing playing nothing is added.
    public func addDecision(for id: String, now: ContinuousClock.Instant, heardDelay: Duration) -> AddDecision {
        guard enabled else { return .refuse }
        if currentID == id { return .add }
        guard currentID != nil, let changedAt else { return .refuse }
        let remaining = heardDelay - (now - changedAt)
        return remaining <= .zero ? .add : .wait(remaining)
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
