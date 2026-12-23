import CrossplayCore
import Foundation
import MusicKit
import Observation
import os

/// Runs the mirror: feeds events to the pure `MirrorEngine`, performs its actions on the clients, and
/// feeds the results back as events.
@MainActor @Observable
final class MirrorCoordinator {
    private(set) var status: MirrorStatus = .off
    private(set) var currentTrack: SpotifyTrack?
    private(set) var isEnabled = false
    /// Whether the Apple Music account can take added songs; the menu warns when it cannot.
    let librarySync = LibrarySyncStatus()

    @ObservationIgnored var engine = MirrorEngine()
    @ObservationIgnored private let scripts = ScriptRunner()
    /// Runs the library lookups on their own actor: a script already sent cannot be recalled, so a slow
    /// library query must not hold up the Spotify commands (pause, release, volume) on `scripts`.
    @ObservationIgnored private let libraryScripts = ScriptRunner()
    /// Spotify's own runner, so releasing Spotify never waits for a Music command that has not answered.
    @ObservationIgnored private let spotifyScripts = ScriptRunner()
    @ObservationIgnored private let spotify: SpotifyClient
    @ObservationIgnored let music: MusicClient
    @ObservationIgnored private let store: MatchStore
    @ObservationIgnored private let pipeline: ResolvePipeline
    @ObservationIgnored private let preloader: Preloader
    @ObservationIgnored private let volume: SpotifyVolumeGuard
    @ObservationIgnored private let jobs: AsyncStream<Job>
    @ObservationIgnored private let jobSink: AsyncStream<Job>.Continuation
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var resolveTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    /// The limit on how long Spotify stays paused for a start; cancelled by the next hold and by a release.
    @ObservationIgnored private var holdTimeoutTask: Task<Void, Never>?
    /// Waits out the end of the old song for a tail; cancelled by the next tail and on shutdown.
    @ObservationIgnored private var tailTask: Task<Void, Never>?
    /// Checks Music.app's position against Spotify's (see `MirrorCoordinator+Drift.swift`).
    @ObservationIgnored var driftTask: Task<Void, Never>?
    /// Waits to see whether Music.app stays stopped mid-song; replaced by the next stop.
    @ObservationIgnored var stopCheckTask: Task<Void, Never>?
    /// Bumped each time the engine emits a volume restore, which drops any mute still queued before it.
    @ObservationIgnored private var muteEpoch = 0
    @ObservationIgnored private var started = false
    /// What Spotify's last snapshot said, and the watch mode requested from the client.
    @ObservationIgnored private(set) var spotifyPlaying = false
    @ObservationIgnored private var spotifyOnConnect = false
    @ObservationIgnored private var watch = SpotifyWatch.off
    @ObservationIgnored private var watchUpdate: Task<Void, Never>?
    @ObservationIgnored private var restoringStale = false
    private static let launchRestoreAttempts = 5
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "mirror")

    /// Actions run one at a time in the order the engine emitted them. A barrier resumes once every
    /// job before it has finished.
    private enum Job: Sendable {
        case action(MirrorAction, muteEpoch: Int)
        case barrier(CheckedContinuation<Void, Never>)
    }

    init(account: SpotifyAccount) {
        spotify = SpotifyClient(scripts: spotifyScripts)
        music = MusicClient(scripts: scripts)
        let store = MatchStore(scripts: libraryScripts)
        self.store = store
        let library = LibraryMatcher(scripts: libraryScripts)
        let stager = LibraryStager(scripts: scripts)
        let api: @Sendable () async -> SpotifyWebAPI? = { await account.api }
        let index = IsrcIndex()
        let catalog = CatalogMatcher(search: CatalogSearchMatcher(), index: index, api: api)
        let preloader = Preloader(
            store: store, library: library, catalog: catalog, stager: stager, index: index, api: api)
        self.preloader = preloader
        pipeline = ResolvePipeline(
            store: store, library: library, catalog: catalog, stager: stager, preloader: preloader)
        volume = SpotifyVolumeGuard(spotify: spotify)
        (jobs, jobSink) = AsyncStream.makeStream()
    }

    /// Starts observing Spotify and Music.app and running actions. Safe to call once.
    func start() {
        guard !started else { return }
        librarySync.start()
        started = true
        let spotifyUpdates = spotify.updates
        let musicEvents = music.events
        let launches = spotify.launches
        let queue = jobs
        tasks = [
            Task { [weak self] in
                for await playback in spotifyUpdates { self?.receive(playback) }
            },
            Task { [weak self] in
                for await event in musicEvents { await self?.receive(event) }
            },
            Task { [weak self] in
                for await _ in launches { await self?.restoreStaleVolume() }
            },
            Task { [weak self] in
                for await job in queue {
                    switch job {
                    case .action(let action, let epoch): await self?.perform(action, muteEpoch: epoch)
                    case .barrier(let continuation): continuation.resume()
                    }
                }
            },
        ]
        Task {
            await spotify.start()
            await music.start()
            if ScriptRunner.isRunning(ScriptRunner.spotifyBundleID) { await restoreStaleVolume() }
        }
    }

    // MARK: Menu commands

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        preloader.setEnabled(enabled)
        guard enabled else {
            feed(.disabled)
            return
        }
        Task { await beginMirroring() }
    }

    func requestMusicAuthorization() async {
        let result = await MusicAuthorization.request()
        if result == .authorized { librarySync.start() }
        if result == .authorized, isEnabled { feed(.enabled) }
    }

    /// Disables the mirror and waits for its cleanup actions (release Spotify, restore volume, pause
    /// Music) to run, behind everything already queued so none can land after them, then saves the
    /// remembered matches.
    func shutdown() async {
        isEnabled = false
        preloader.setEnabled(false)
        enqueue(process(.disabled))
        await withCheckedContinuation { jobSink.yield(.barrier($0)) }
        jobSink.finish()
        await store.flush()
        tasks.forEach { $0.cancel() }
        tailTask?.cancel()
        driftTask?.cancel()
        stopCheckTask?.cancel()
        await spotify.stop()
        await music.stop()
    }

    // MARK: Events

    func process(_ event: MirrorEvent) -> [MirrorAction] {
        let before = engine.status
        let hadTrack = engine.currentTrackID != nil
        let result = engine.handle(event, at: .now)
        status = engine.status
        // Nothing is playing any more: the preloader must not count time since the last song started.
        if hadTrack, engine.currentTrackID == nil { preloader.trackChanged(currentID: nil) }
        preloader.setForegroundBusy(engine.isHolding || [.matching, .addingToLibrary, .staging].contains(status))
        DiagnosticsLog.log("engine event: \(event) -> actions \(result); status \(before) -> \(engine.status); current=\(engine.currentTrackID ?? "-") mirroring=\(engine.isMirroring)")
        updateWatch()
        updateDrift()
        return result
    }

    /// Reads the position while Music.app follows a playing Spotify, which is when a jump matters. Reads
    /// Core Audio's output flag while Spotify plays to a Connect device and something waits for it to
    /// come back: the mirror, or a volume Crossplay muted.
    private func watchMode() -> SpotifyWatch {
        if (engine.isMirroring || engine.status == .staging) && spotifyPlaying { return .position }
        // While Spotify is held paused a seek posts no event, and it moves where the song starts.
        if engine.isHolding { return .position }
        // Never blind while enabled: any return of Mac output triggers a snapshot, whatever state the
        // engine is in (Spotify can read as stopped for a moment during a handoff).
        if isEnabled, ScriptRunner.isRunning(ScriptRunner.spotifyBundleID) { return .output }
        if !isEnabled, spotifyOnConnect, volume.isMuted { return .output }
        return .off
    }

    private func updateWatch() {
        let wanted = watchMode()
        guard wanted != watch else { return }
        watch = wanted
        DiagnosticsLog.log("spotify watch mode: \(wanted)")
        // Chained so a quick change reaches the client in order.
        let previous = watchUpdate
        watchUpdate = Task { [spotify] in
            await previous?.value
            await spotify.setWatch(wanted)
        }
    }

    private func feed(_ event: MirrorEvent) {
        enqueue(process(event))
    }

    func enqueue(_ actions: [MirrorAction]) {
        for action in actions {
            jobSink.yield(.action(action, muteEpoch: muteEpoch))
            if action == .restoreSpotifyVolume { muteEpoch += 1 }
        }
    }

    private func receive(_ playback: SpotifyPlayback) {
        currentTrack = playback.state == .stopped ? nil : playback.track
        spotifyPlaying = playback.state == .playing
        spotifyOnConnect = spotifyPlaying && !playback.outputActive
        feed(.spotify(playback))
        preloader.setPlaying(spotifyPlaying)
        // The mirror is off: a volume it left muted comes back as soon as Spotify plays on the Mac again.
        if !isEnabled, !spotifyOnConnect, volume.isMuted { Task { await restoreStaleVolume() } }
    }

    /// Attaches what the engine needs to tell a natural end from a skip: a fresh Spotify position, only
    /// while Spotify is still on the mirrored track (a later track's position would mean "not ended"),
    /// and, when Music.app moved to another track, which way it moved.
    private func receive(_ event: MusicClient.Event) async {
        guard isEnabled else { return }
        if event.state == .playing { stopCheckTask?.cancel() }
        var position: Double?
        if let snapshot = try? await spotify.snapshot(), snapshot.state != .stopped,
            snapshot.track?.id == engine.currentTrackID
        {
            position = snapshot.estimatedPosition(at: .now)
        }
        var direction = SkipDirection.unknown
        if event.state == .playing, let mirrored = engine.mirroredPersistentIDHex,
            let new = event.persistentIDHex, new != mirrored
        {
            direction = await music.direction(from: mirrored, to: new)
        }
        DiagnosticsLog.log("music event: \(event.state.rawValue) id=\(event.persistentIDHex ?? "-"); attached spotifyPosition=\(position.map { String(format: "%.1f", $0) } ?? "nil") direction=\(direction)")
        feed(.music(
            state: event.state, persistentIDHex: event.persistentIDHex,
            spotifyPositionSeconds: position, direction: direction))
    }

    /// Spotify launched (or the app started) with the muted flag still set and the mirror off: restore.
    /// A launching Spotify may not answer AppleScript yet, so this retries briefly.
    private func restoreStaleVolume() async {
        guard !restoringStale else { return }
        restoringStale = true
        defer { restoringStale = false }
        for _ in 0..<Self.launchRestoreAttempts {
            guard !isEnabled, volume.isMuted else { return }
            _ = await volume.restore()
            guard volume.isMuted else { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Asks for the permissions first and only then enables the engine, so Spotify events cannot start
    /// resolving while a permission prompt is still open.
    private func beginMirroring() async {
        var authorization = MusicAuthorization.currentStatus
        if authorization == .notDetermined { authorization = await MusicAuthorization.request() }
        librarySync.start()
        let spotifyID = ScriptRunner.spotifyBundleID
        let spotifyDenied = await scripts.permission(for: spotifyID, ask: true) == .denied
        guard isEnabled else { return }
        guard authorization == .authorized, !spotifyDenied else {
            feed(.enabled)
            feed(.permission(authorization != .authorized ? .appleMusicAccess : .automation(bundleID: spotifyID)))
            return
        }
        // Spotify posts no event for a seek, so the last snapshot can be from before one made while the
        // mirror was off: read it fresh so the start begins where Spotify is now.
        if let snapshot = try? await spotify.snapshot() { receive(snapshot) }
        guard isEnabled else { return }
        feed(.enabled)
    }

    // MARK: Actions

    private func perform(_ action: MirrorAction, muteEpoch epoch: Int) async {
        DiagnosticsLog.log("action start: \(action)")
        switch action {
        case .resolve(let track):
            startResolving(track)
        case .startMusicTimeout(let id, let seconds):
            timeoutTask?.cancel()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.forgetMatchIfStaging(id)
                self?.feed(.musicStartTimedOut(spotifyID: id))
            }
        case .startHoldTimeout(let id, let seconds):
            holdTimeoutTask?.cancel()
            holdTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.holdTimedOut(id)
            }
        case .startTail(let id, _, let maxSeconds):
            tailTask?.cancel()
            tailTask = Task { [weak self] in
                await self?.waitOutTail(id, maxSeconds: maxSeconds)
            }
        case .checkMusicStopped(let id, let seconds):
            scheduleStopCheck(id, after: seconds)
        case .holdSpotify:
            await attempt("hold Spotify", onFailure: { self.feed(.holdFailed(spotifyID: self.engine.currentTrackID ?? "")) }) {
                try await self.spotify.pause()
            }
        case .releaseSpotify(let position):
            holdTimeoutTask?.cancel()
            await attempt("release Spotify") { try await self.spotify.play(from: position) }
        case .playMusic(let ref, let position):
            await attempt("play in Music") { try await self.music.play(ref, from: position) }
        case .setMusicPosition(let position):
            await attempt("set Music position") { try await self.music.setPosition(position) }
        case .pauseMusic:
            await attempt("pause Music") { try await self.music.pause() }
        case .resumeMusic:
            await attempt("resume Music") { try await self.music.resume() }
            // Music.app can come back from a long pause at the wrong place: check it once it has settled.
            restartDriftTimer(firstCheckAfter: 0.5)
        case .muteSpotify:
            guard epoch == muteEpoch else {
                DiagnosticsLog.log("action dropped: muteSpotify queued before a restore")
                return
            }
            await attempt("mute Spotify") { try await self.volume.mute() }
        case .restoreSpotifyVolume:
            let result = await volume.restore()
            DiagnosticsLog.log("action done: restoreSpotifyVolume \(result); flag muted=\(volume.isMuted)")
            if result == .deferred, isEnabled { feed(.spotifyVolumeRestoreDeferred) }
        case .forwardToSpotify(let command):
            await attempt("forward \(command) to Spotify") {
                switch command {
                case .play: try await self.spotify.play()
                case .pause: try await self.spotify.pause()
                case .next: try await self.spotify.nextTrack()
                case .previous: try await self.spotify.previousTrack()
                }
            }
        }
    }

    /// Runs `body`; an Automation denial blocks the mirror, other failures are logged. `onFailure` runs
    /// first on any failure, before the denial is reported.
    private func attempt(
        _ label: String, onFailure: () -> Void = {}, _ body: () async throws -> Void
    ) async {
        let start = ContinuousClock.now
        do {
            try await body()
            DiagnosticsLog.log("action done: \(label) in \(DiagnosticsLog.elapsed(since: start))")
        } catch ScriptError.permissionDenied(let bundleID) {
            DiagnosticsLog.log("action failed: \(label): automation denied for \(bundleID)")
            onFailure()
            feed(.permission(.automation(bundleID: bundleID)))
        } catch ScriptError.notRunning {
            DiagnosticsLog.log("action failed: \(label): target app is not running")
            onFailure()
        } catch {
            DiagnosticsLog.log("action failed: \(label) after \(DiagnosticsLog.elapsed(since: start)): \(error)")
            onFailure()
        }
    }

    /// Sleeps until Music.app has about finished the old song, capped at `maxSeconds`, then reports the
    /// tail over. The short lead keeps Music.app from starting its own next song before `playMusic` arrives.
    /// A failed or empty read ends the tail at once. The engine's music-event path is the fallback.
    private func waitOutTail(_ id: String, maxSeconds: Double) async {
        let remaining = (try? await music.remaining()) ?? nil
        let wait = min(max((remaining ?? 0) - 0.15, 0), maxSeconds)
        DiagnosticsLog.log("tail: \(id) Music has \(remaining.map { String(format: "%.2f", $0) } ?? "nil") s left, waiting \(String(format: "%.2f", wait)) s")
        try? await Task.sleep(for: .seconds(wait))
        guard !Task.isCancelled else { return }
        feed(.tailEnded(spotifyID: id))
    }

    /// The hold's cleanup must not wait behind a Music command that has not answered, so Spotify's part
    /// (volume restore, then release) runs at once and only the Music pause goes through the queue.
    private func holdTimedOut(_ id: String) {
        forgetMatchIfStaging(id)
        var immediate: [MirrorAction] = []
        var queued: [MirrorAction] = []
        for action in process(.holdTimedOut(spotifyID: id)) {
            switch action {
            case .restoreSpotifyVolume, .releaseSpotify: immediate.append(action)
            default: queued.append(action)
            }
        }
        enqueue(queued)
        // A mute still queued before the restore must not land after it.
        let epoch = muteEpoch
        if immediate.contains(.restoreSpotifyVolume) { muteEpoch += 1 }
        guard !immediate.isEmpty else { return }
        Task { for action in immediate { await perform(action, muteEpoch: epoch) } }
    }

    /// A song that Music.app did not start in time is a bad match, so it is not remembered.
    private func forgetMatchIfStaging(_ trackID: String) {
        guard engine.isStaging, engine.currentTrackID == trackID else { return }
        DiagnosticsLog.log("match store: forgetting \(trackID), Music did not start it in time")
        Task { await store.remove(spotifyID: trackID) }
    }

    // MARK: Resolving

    private func startResolving(_ track: SpotifyTrack) {
        // Only the newest track matters, so every earlier resolve stops, whatever its track.
        for (id, entry) in resolveTasks {
            entry.task.cancel()
            DiagnosticsLog.log("resolve cancelled, superseded by \(track.id): \(id)")
        }
        resolveTasks.removeAll()
        let token = UUID()
        let task = Task { [weak self] in
            await self?.resolve(track)
            self?.finishResolving(track.id, token: token)
        }
        resolveTasks[track.id] = (token, task)
        preloader.trackChanged(currentID: track.id)
    }

    /// Drops a finished entry, unless a newer resolve for the same track has replaced it.
    private func finishResolving(_ trackID: String, token: UUID) {
        if resolveTasks[trackID]?.token == token { resolveTasks[trackID] = nil }
    }

    /// The engine clears its track on Connect, stop, disable and block, so a result for a song
    /// Spotify has left (or that the mirror no longer follows) is never current.
    private func isCurrent(_ trackID: String) -> Bool {
        engine.currentTrackID == trackID && !Task.isCancelled
    }

    private func reportAdding(_ trackID: String) {
        if isCurrent(trackID) { feed(.addingToLibrary(spotifyID: trackID)) }
    }

    private func resolve(_ track: SpotifyTrack) async {
        let start = ContinuousClock.now
        DiagnosticsLog.log("resolve start: \(track.id) \"\(track.title)\" by \(track.artist)")
        defer { DiagnosticsLog.log("resolve end: \(track.id) after \(DiagnosticsLog.elapsed(since: start)); current=\(isCurrent(track.id))") }
        do {
            guard MusicAuthorization.currentStatus == .authorized else {
                if isCurrent(track.id) { feed(.permission(.appleMusicAccess)) }
                return
            }
            let ref = try await pipeline.resolve(
                track,
                stillCurrent: { await self.isCurrent(track.id) },
                onAdding: { await self.reportAdding(track.id) })
            guard isCurrent(track.id) else { return }
            if let ref {
                feed(.matched(spotifyID: track.id, ref))
            } else {
                feed(.unmatched(spotifyID: track.id))
            }
        } catch is CancellationError {
            DiagnosticsLog.log("resolve cancelled: \(track.id)")
            return
        } catch ScriptError.permissionDenied(let bundleID) {
            if isCurrent(track.id) { feed(.permission(.automation(bundleID: bundleID))) }
        } catch {
            DiagnosticsLog.log("resolve failed: \(track.id): \(error)")
            if isCurrent(track.id) { feed(.failed(spotifyID: track.id, reason: Self.reason(for: error))) }
        }
    }

    private static func reason(for error: Error) -> String {
        switch error {
        case StagingError.timedOut: "Apple Music did not add the song in time"
        case let error as ScriptError: error.description
        case let error as LibraryAPIError: error.description
        default: error.localizedDescription
        }
    }
}
