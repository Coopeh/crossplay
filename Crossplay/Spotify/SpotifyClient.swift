import AppKit
import CrossplayCore
import Foundation
import os

/// Reads and controls Spotify through AppleScript and publishes its playback as a stream of snapshots.
/// Every snapshot, whether triggered by a Spotify notification, Spotify launching or quitting, or a
/// change in Core Audio output, is a fresh read.
/// How often, and what, `SpotifyClient` reads on its own while nothing notifies it.
enum SpotifyWatch: Sendable, Equatable {
    case off
    /// A full snapshot once a second, to see seeks.
    case position
    /// Core Audio's output flag once a second, with no Apple Events; a snapshot when it reads active.
    case output
}

actor SpotifyClient {
    nonisolated let updates: AsyncStream<SpotifyPlayback>
    /// Yields each time the Spotify app launches.
    nonisolated let launches: AsyncStream<Void>
    private let continuation: AsyncStream<SpotifyPlayback>.Continuation
    private let launchContinuation: AsyncStream<Void>.Continuation
    private let scripts: ScriptRunner
    private var observers: [Task<Void, Never>] = []
    private var settleTask: Task<Void, Never>?
    /// True from holding a snapshot until its re-read runs or a newer refresh replaces it.
    private var settlePending = false
    private var lastPublished: SpotifyPlayback?
    private var watch = SpotifyWatch.off
    private var watchTask: Task<Void, Never>?
    private var audioOutput: SpotifyAudioOutput?
    private static let bundleID = ScriptRunner.spotifyBundleID
    private static let pollInterval = Duration.seconds(1)
    /// In `.position` mode the cheap output read runs this often between the full snapshots.
    private static let outputCheckInterval = Duration.milliseconds(250)
    private static let outputChecksPerSnapshot = 4
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "spotify")

    private static let snapshotScript = """
        tell application "Spotify"
            set stateName to "stopped"
            if player state is playing then
                set stateName to "playing"
            else if player state is paused then
                set stateName to "paused"
            end if
            if stateName is "stopped" then return {stateName}
            set t to current track
            return {stateName, (id of t), (name of t), (artist of t), (album of t), (duration of t), player position}
        end tell
        """

    init(scripts: ScriptRunner) {
        self.scripts = scripts
        (updates, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
        (launches, launchContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Starts observing Spotify. Safe to call once.
    func start() {
        guard observers.isEmpty else { return }
        observers = [
            observe(DistributedNotificationCenter.default(), name: Notification.Name("com.spotify.client.PlaybackStateChanged"), source: .notification),
            observe(NSWorkspace.shared.notificationCenter, name: NSWorkspace.didLaunchApplicationNotification, source: .launch, spotifyOnly: true, isLaunch: true),
            observe(NSWorkspace.shared.notificationCenter, name: NSWorkspace.didTerminateApplicationNotification, source: .terminate, spotifyOnly: true),
        ]
        let output = SpotifyAudioOutput { [weak self] in
            guard let self else { return }
            Task { await self.publishSnapshot(source: .audioListener) }
        }
        output.start()
        audioOutput = output
    }

    func stop() {
        observers.forEach { $0.cancel() }
        observers = []
        settleTask?.cancel()
        settlePending = false
        setWatch(.off)
        audioOutput?.stop()
        audioOutput = nil
    }

    /// Spotify posts nothing when the position jumps within a track, and Core Audio's output listener
    /// does not fire reliably when playback moves to or from a Connect device, so these reads run on a
    /// timer. Both publish through the same path as notifications. Idempotent.
    func setWatch(_ mode: SpotifyWatch) {
        guard mode != watch else { return }
        watch = mode
        watchTask?.cancel()
        watchTask = nil
        guard mode != .off else { return }
        let interval = mode == .position ? Self.outputCheckInterval : Self.pollInterval
        watchTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                tick += 1
                await self?.watchTick(mode, fullSnapshot: tick % Self.outputChecksPerSnapshot == 0)
            }
        }
    }

    /// Skipped while a settle re-read is pending, because a refresh would cancel the hold every tick.
    /// `.position` takes a full snapshot every `outputChecksPerSnapshot` ticks and, between them, reads
    /// only Core Audio so playback moving to a Connect device is seen within a quarter of a second.
    private func watchTick(_ mode: SpotifyWatch, fullSnapshot: Bool) async {
        guard !settlePending else { return }
        switch mode {
        case .off:
            return
        case .position:
            if fullSnapshot {
                await refresh(source: .poll)
            } else if let last = lastPublished, last.state == .playing, last.outputActive,
                SpotifyAudioOutput.isOutputActive() == false
            {
                await refresh(source: .outputPoll)
            }
        case .output:
            if SpotifyAudioOutput.isOutputActive() == true { await refresh(source: .outputPoll) }
        }
    }

    // MARK: Reads and commands

    /// A fresh read. A Spotify that is not running reads as stopped.
    func snapshot() async throws -> SpotifyPlayback {
        let now = Date.now
        let output = SpotifyAudioOutput.isOutputActive() ?? false
        let descriptor: NSAppleEventDescriptor
        do {
            descriptor = try await scripts.run(Self.snapshotScript, target: Self.bundleID, cached: true)
        } catch ScriptError.notRunning {
            return SpotifyPlayback(state: .stopped, track: nil, positionSeconds: 0, outputActive: false, capturedAt: now)
        }
        return Self.playback(from: descriptor, outputActive: output, capturedAt: now)
    }

    func volume() async throws -> Int {
        let result = try await scripts.run(
            "tell application \"Spotify\" to return sound volume", target: Self.bundleID, cached: true)
        return Int(result.int32Value)
    }

    func setVolume(_ volume: Int) async throws {
        let clamped = min(100, max(0, volume))
        _ = try await scripts.run(
            "tell application \"Spotify\" to set sound volume to \(clamped)", target: Self.bundleID)
    }

    func play() async throws { try await command("play") }

    /// Moves Spotify to `position` and plays, in one script so no audio starts at the old position.
    func play(from position: Double) async throws {
        _ = try await scripts.run(
            """
            tell application "Spotify"
                set player position to \(AppleScriptText.seconds(position))
                play
            end tell
            """, target: Self.bundleID)
    }

    func pause() async throws { try await command("pause") }
    func nextTrack() async throws { try await command("next track") }
    func previousTrack() async throws { try await command("previous track") }

    private func command(_ verb: String) async throws {
        _ = try await scripts.run("tell application \"Spotify\" to \(verb)", target: Self.bundleID, cached: true)
    }

    // MARK: Publishing

    /// What caused a snapshot to be taken, for the diagnostics log.
    enum SnapshotSource: String {
        case notification, launch, terminate, poll
        case outputPoll = "output-poll"
        case audioListener = "audio-listener"
        case settle = "settle-reread"
    }

    private func observe(
        _ center: NotificationCenter, name: Notification.Name, source: SnapshotSource,
        spotifyOnly: Bool = false, isLaunch: Bool = false
    ) -> Task<Void, Never> {
        Task { [weak self] in
            for await notification in center.notifications(named: name) {
                if spotifyOnly {
                    let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    guard app?.bundleIdentifier == Self.bundleID else { continue }
                }
                DiagnosticsLog.log("spotify trigger: \(source.rawValue) (\(name.rawValue))")
                if isLaunch { await self?.announceLaunch() }
                await self?.refresh(source: source)
            }
        }
    }

    private func announceLaunch() {
        launchContinuation.yield()
    }

    /// Publishes a snapshot. A playing snapshot whose output reads 0 is held for the settle delay and
    /// re-read, because Core Audio output starts a moment after playback. Output dropping mid-song is
    /// not held: output was already running, so it is a move to a Connect device, not a late start.
    private func refresh(source: SnapshotSource) async {
        settleTask?.cancel()
        settlePending = false
        guard let current = await readForPublishing() else { return }
        // Spotify's AppleScript briefly reads stopped while playback hands over to another device.
        if current.state == .stopped, lastPublished?.state == .playing,
            ScriptRunner.isRunning(Self.bundleID)
        {
            hold(current, source: source, reason: "stopped right after playing")
            return
        }
        if current.state == .playing, !current.outputActive {
            if let last = lastPublished, last.state == .playing, last.outputActive,
                last.track?.id == current.track?.id
            {
                publish(current, source: source, note: "output dropped mid-track, no hold")
                return
            }
            hold(current, source: source, reason: nil)
            return
        }
        publish(current, source: source)
    }

    /// Withholds a snapshot that may be a transient and publishes a fresh read after the settle delay,
    /// whatever it says.
    private func hold(_ held: SpotifyPlayback, source: SnapshotSource, reason: String?) {
        DiagnosticsLog.log("spotify snapshot held (\(source.rawValue)): \(reason.map { $0 + ": " } ?? "")\(Self.describe(held)); re-read in \(SpotifyAudioOutput.settleDelay) s")
        settlePending = true
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SpotifyAudioOutput.settleDelay))
            guard !Task.isCancelled else {
                DiagnosticsLog.log("spotify settle re-read cancelled")
                return
            }
            await self?.settleElapsed()
        }
    }

    private func settleElapsed() async {
        settlePending = false
        await publishSnapshot(source: .settle)
    }

    private func publishSnapshot(source: SnapshotSource) async {
        if let current = await readForPublishing() { publish(current, source: source) }
    }

    private func publish(_ playback: SpotifyPlayback, source: SnapshotSource, note: String? = nil) {
        lastPublished = playback
        DiagnosticsLog.log("spotify snapshot published (\(source.rawValue)): \(note.map { $0 + ": " } ?? "")\(Self.describe(playback))")
        continuation.yield(playback)
    }

    private static func describe(_ playback: SpotifyPlayback) -> String {
        "state=\(playback.state.rawValue) track=\(playback.track?.id ?? "-") position=\(String(format: "%.1f", playback.positionSeconds)) outputActive=\(playback.outputActive)"
    }

    private func readForPublishing() async -> SpotifyPlayback? {
        do {
            return try await snapshot()
        } catch {
            Self.logger.error("snapshot failed: \(String(describing: error), privacy: .public)")
            DiagnosticsLog.log("spotify snapshot failed: \(error)")
            return nil
        }
    }

    private static func playback(
        from descriptor: NSAppleEventDescriptor, outputActive: Bool, capturedAt: Date
    ) -> SpotifyPlayback {
        let state = PlaybackState(rawValue: descriptor.atIndex(1)?.stringValue ?? "") ?? .stopped
        guard state != .stopped, descriptor.numberOfItems >= 7,
            let id = descriptor.atIndex(2)?.stringValue
        else {
            return SpotifyPlayback(state: .stopped, track: nil, positionSeconds: 0, outputActive: false, capturedAt: capturedAt)
        }
        let track = SpotifyTrack(
            id: id,
            title: descriptor.atIndex(3)?.stringValue ?? "",
            artist: descriptor.atIndex(4)?.stringValue ?? "",
            album: descriptor.atIndex(5)?.stringValue ?? "",
            durationSeconds: Double(descriptor.atIndex(6)?.int32Value ?? 0) / 1000)
        return SpotifyPlayback(
            state: state, track: track, positionSeconds: descriptor.atIndex(7)?.doubleValue ?? 0,
            outputActive: outputActive, capturedAt: capturedAt)
    }
}
