import AppKit
import CrossplayCore
import Foundation
import os

/// Reads and controls Spotify through AppleScript and publishes its playback as a stream of snapshots.
/// Every snapshot, whether triggered by a Spotify notification, Spotify launching or quitting, or a
/// change in Core Audio output, is a fresh read.
actor SpotifyClient {
    nonisolated let updates: AsyncStream<SpotifyPlayback>
    /// Yields each time the Spotify app launches.
    nonisolated let launches: AsyncStream<Void>
    private let continuation: AsyncStream<SpotifyPlayback>.Continuation
    private let launchContinuation: AsyncStream<Void>.Continuation
    private let scripts: ScriptRunner
    private var observers: [Task<Void, Never>] = []
    private var settleTask: Task<Void, Never>?
    private var audioOutput: SpotifyAudioOutput?
    private static let bundleID = ScriptRunner.spotifyBundleID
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
        audioOutput?.stop()
        audioOutput = nil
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
    func pause() async throws { try await command("pause") }
    func nextTrack() async throws { try await command("next track") }
    func previousTrack() async throws { try await command("previous track") }

    private func command(_ verb: String) async throws {
        _ = try await scripts.run("tell application \"Spotify\" to \(verb)", target: Self.bundleID, cached: true)
    }

    // MARK: Publishing

    /// What caused a snapshot to be taken, for the diagnostics log.
    enum SnapshotSource: String {
        case notification, launch, terminate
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
    /// re-read, because Core Audio output starts a moment after playback.
    private func refresh(source: SnapshotSource) async {
        settleTask?.cancel()
        guard let current = await readForPublishing() else { return }
        if current.state == .playing, !current.outputActive {
            DiagnosticsLog.log("spotify snapshot held (\(source.rawValue)): \(Self.describe(current)); re-read in \(SpotifyAudioOutput.settleDelay) s")
            settleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(SpotifyAudioOutput.settleDelay))
                guard !Task.isCancelled else {
                    DiagnosticsLog.log("spotify settle re-read cancelled")
                    return
                }
                await self?.publishSnapshot(source: .settle)
            }
            return
        }
        publish(current, source: source)
    }

    private func publishSnapshot(source: SnapshotSource) async {
        if let current = await readForPublishing() { publish(current, source: source) }
    }

    private func publish(_ playback: SpotifyPlayback, source: SnapshotSource) {
        DiagnosticsLog.log("spotify snapshot published (\(source.rawValue)): \(Self.describe(playback))")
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
