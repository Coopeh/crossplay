import CrossplayCore
import Foundation
import MusicKit
import Synchronization

/// Matches and stages the next few queued Spotify songs while the current one plays, so each starts in
/// Music.app without waiting. The decisions (window, gate, promotion, add rule, staging order) are
/// `PreloadPlan`, `PreloadState` and `PreloadSchedule` in `CrossplayCore`; this actor holds the tasks.
///
/// The queue is read on every track change and every `queueReadInterval`. Each planned song is matched
/// first (library, then catalog), and the songs that need adding are then staged one at a time. A
/// foreground resolve that needs a song being preloaded joins it instead of staging it twice, which
/// promotes it past the gate. Songs not yet in the library are added only once the current song has
/// played `heardDelay`, so a song skipped at once adds nothing.
actor Preloader {
    static let queueReadInterval = Duration.seconds(15)
    static let heardDelay = Duration.seconds(10)

    /// Set from the main actor in call order, so it lives outside the actor.
    private nonisolated let shared = Mutex(PreloadState())
    private let store: MatchStore
    private let library: LibraryMatcher
    private let catalog: CatalogMatcher
    private let stager: LibraryStager
    private let index: IsrcIndex
    private let api: @Sendable () async -> SpotifyWebAPI?

    private var inFlight: [String: Task<MusicTrackRef?, Error>] = [:]
    private var schedule = PreloadSchedule()
    private var backoff = PreloadBackoff()
    private var foregroundTokens: Set<UUID> = []
    private var reader: Task<Void, Never>?
    private var readToken = UUID()
    private var timer: Task<Void, Never>?
    private var parked: [UUID: CheckedContinuation<Void, Never>] = [:]

    init(
        store: MatchStore, library: LibraryMatcher, catalog: CatalogMatcher, stager: LibraryStager,
        index: IsrcIndex, api: @escaping @Sendable () async -> SpotifyWebAPI?
    ) {
        self.store = store
        self.library = library
        self.catalog = catalog
        self.stager = stager
        self.index = index
        self.api = api
    }

    // MARK: Coordinator

    /// Turning it off cancels every preload and the queue timer.
    nonisolated func setEnabled(_ enabled: Bool) {
        shared.withLock { $0.setEnabled(enabled) }
        Task { await self.reconcile() }
    }

    nonisolated func trackChanged(currentID: String?) {
        shared.withLock { $0.trackChanged(currentID: currentID, at: .now) }
        Task { await self.currentChanged() }
    }

    /// Whether Spotify is playing. Only playing time counts toward the heard delay.
    nonisolated func setPlaying(_ playing: Bool) {
        guard shared.withLock({ $0.setPlaying(playing, at: .now) }) else { return }
        Task { await self.wake() }
    }

    /// True while the engine is matching, adding, staging or holding Spotify for the foreground song.
    nonisolated func setForegroundBusy(_ busy: Bool) {
        shared.withLock { $0.setForegroundBusy(busy) }
        Task { await self.wake() }
    }

    // MARK: Foreground

    /// A foreground resolve holds the gate from here to `endForeground`. Tokens, not a flag, so a
    /// cancelled resolve ending late cannot release a newer one.
    func beginForeground() -> UUID {
        let token = UUID()
        foregroundTokens.insert(token)
        return token
    }

    func endForeground(_ token: UUID) {
        foregroundTokens.remove(token)
        wake()
    }

    /// The result of a preload already working on `spotifyID`, promoting it past the gate while the song
    /// is current. Nil when there is none, or it was cancelled, failed or found no match: the caller
    /// then resolves the song itself. Throws `CancellationError` when the caller is cancelled; the
    /// preload keeps running.
    func join(_ spotifyID: String) async throws -> MusicTrackRef? {
        guard let task = inFlight[spotifyID] else { return nil }
        _ = shared.withLock { $0.promote(spotifyID) }
        wake()
        let (outcomes, sink) = AsyncStream.makeStream(of: Result<MusicTrackRef?, Error>.self)
        Task {
            sink.yield(await task.result)
            sink.finish()
        }
        for await outcome in outcomes {
            switch outcome {
            case .success(let ref):
                DiagnosticsLog.log("preload: joined \(spotifyID) -> \(ref?.persistentIDHex ?? "no match")")
                return ref
            case .failure(let error):
                DiagnosticsLog.log("preload: join of \(spotifyID) found it \(error is CancellationError ? "cancelled" : "failed: \(error)")")
                return nil
            }
        }
        throw CancellationError()
    }

    // MARK: Lifecycle

    private func reconcile() {
        if shared.withLock({ $0.enabled }) {
            if timer == nil { timer = Task { await self.tick() } }
        } else {
            timer?.cancel()
            timer = nil
            reader?.cancel()
            reader = nil
            for task in inFlight.values { task.cancel() }
        }
        wake()
    }

    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.queueReadInterval)
            guard !Task.isCancelled else { return }
            if reader == nil { startRead() }
        }
    }

    private func currentChanged() {
        guard shared.withLock({ $0.enabled }) else { return }
        wake()
        reader?.cancel()
        // With nothing playing there is no queue worth reading, and nothing may be added.
        if shared.withLock({ $0.currentID }) != nil { startRead() }
    }

    // MARK: Queue

    private func startRead() {
        let token = UUID()
        readToken = token
        reader = Task {
            await self.readRound()
            self.readFinished(token)
        }
    }

    private func readFinished(_ token: UUID) {
        if readToken == token { reader = nil }
    }

    private func readRound() async {
        guard MusicAuthorization.currentStatus == .authorized, let api = await api() else { return }
        let start = ContinuousClock.now
        let queue: SpotifyQueue
        do throws(SpotifyAPIError) {
            queue = try await api.queue()
        } catch {
            switch error {
            case .rateLimited, .quotaExceeded, .signedOut, .cancelled: break
            default: DiagnosticsLog.log("preload: queue read failed: \(error)")
            }
            return
        }
        guard !Task.isCancelled else { return }
        await index.record(queue)
        let current = shared.withLock { $0.currentID }
        if let queued = queue.current?.spotifyID, let current, queued != current {
            DiagnosticsLog.log("preload: queue current \(queued) differs from Spotify app \(current)")
        }
        for id in PreloadPlan.cancelled(inFlight: Set(inFlight.keys), upcoming: queue.upcoming, currentID: current) {
            inFlight[id]?.cancel()
            DiagnosticsLog.log("preload: \(id) left the queue window, cancelled")
        }
        let known = await store.knownIDs(among: queue.upcoming.prefix(3).map(\.spotifyID))
        guard !Task.isCancelled else { return }
        let window = PreloadPlan.window(upcoming: queue.upcoming, currentID: current)
        let backedOff = backoff.blocked(now: .now, window: window)
        let plan = PreloadPlan.next(
            upcoming: queue.upcoming, currentID: current,
            known: known.union(inFlight.keys).union(backedOff))
        DiagnosticsLog.log("preload: queue read in \(DiagnosticsLog.elapsed(since: start)), planned \(plan.map(\.spotifyID))")
        // Every planned song joins the schedule before any starts, so none stages ahead of a match.
        for item in plan { schedule.add(item.spotifyID) }
        for item in plan { startPreload(item) }
    }

    // MARK: Preloading

    private func startPreload(_ item: QueuedTrack) {
        let id = item.spotifyID
        let start = ContinuousClock.now
        let task = Task { try await self.preload(item) }
        inFlight[id] = task
        Task {
            let result = await task.result
            self.preloadEnded(id, task: task, result: result, start: start)
        }
    }

    private func preloadEnded(
        _ id: String, task: Task<MusicTrackRef?, Error>, result: Result<MusicTrackRef?, Error>,
        start: ContinuousClock.Instant
    ) {
        if inFlight[id] == task { inFlight[id] = nil }
        shared.withLock { $0.clearPromotion(id) }
        schedule.finish(id)
        wake()
        switch result {
        case .success(.some):
            DiagnosticsLog.log("preload: \(id) ready in \(DiagnosticsLog.elapsed(since: start))")
        case .success(nil):
            backoff.record(id, at: .now)
            DiagnosticsLog.log("preload: \(id) has no match")
        case .failure(let error):
            if !(error is CancellationError) { backoff.record(id, at: .now) }
            DiagnosticsLog.log("preload: \(id) failed: \(error is CancellationError ? "cancelled" : "\(error)")")
        }
    }

    /// Match phase (library, then catalog), then the staging turn, then staging.
    private func preload(_ item: QueuedTrack) async throws -> MusicTrackRef? {
        let id = item.spotifyID
        try await waitTurn(for: id)
        if let local = try await library.matchOrMiss(item.track) {
            await store.record(spotifyID: id, ref: local, catalogID: nil)
            return local
        }
        guard let song = try await catalog.match(item.track) else { return nil }
        schedule.matched(id)
        wake()
        while !(shared.withLock { $0.isPromoted(id) } || schedule.mayStage(id)) {
            try Task.checkCancellation()
            await park()
        }
        schedule.beginStaging(id)
        let ref = try await stager.stage(
            song, onAdding: {}, stillCurrent: { await self.mayAdd(id) },
            waitTurn: { try await self.waitTurn(for: id) })
        await store.record(spotifyID: id, ref: ref, catalogID: song.id.rawValue)
        return ref
    }

    // MARK: Gate

    /// Returns once the foreground is idle, or at once for a promoted preload.
    private func waitTurn(for id: String) async throws {
        while !shared.withLock({ $0.gateOpen(for: id, foregroundTokensHeld: !foregroundTokens.isEmpty) }) {
            try Task.checkCancellation()
            await park()
        }
        try Task.checkCancellation()
    }

    /// Whether the song may be added to the library now, by the latest current song and its heard delay.
    private func mayAdd(_ id: String) async -> Bool {
        while !Task.isCancelled {
            switch shared.withLock({ $0.addDecision(for: id, now: .now, heardDelay: Self.heardDelay) }) {
            case .add: return true
            case .refuse: return false
            case .wait(let remaining): await park(timeout: remaining)
            case .suspended: await park()
            }
        }
        return false
    }

    /// Suspends until `wake`, the timeout or cancellation; callers re-check their condition.
    private func park(timeout: Duration? = nil) async {
        let key = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled {
                    continuation.resume()
                    return
                }
                parked[key] = continuation
                if let timeout {
                    Task {
                        try? await Task.sleep(for: timeout)
                        self.unpark(key)
                    }
                }
            }
        } onCancel: {
            Task { await self.unpark(key) }
        }
    }

    private func unpark(_ key: UUID) {
        parked.removeValue(forKey: key)?.resume()
    }

    private func wake() {
        let waiting = parked
        parked = [:]
        for continuation in waiting.values { continuation.resume() }
    }
}
