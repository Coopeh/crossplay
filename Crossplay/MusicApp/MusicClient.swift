import CrossplayCore
import Foundation
import os

/// Plays, pauses and positions Music.app through AppleScript and reports what it is doing.
actor MusicClient {
    struct Event: Sendable, Equatable {
        let state: PlaybackState
        let persistentIDHex: String?
    }

    nonisolated let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let scripts: ScriptRunner
    private var observer: Task<Void, Never>?
    private static let bundleID = ScriptRunner.musicBundleID
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "music")

    init(scripts: ScriptRunner) {
        self.scripts = scripts
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(8))
    }

    /// Starts observing `com.apple.Music.playerInfo`. Safe to call once.
    func start() {
        guard observer == nil else { return }
        observer = Task { [weak self] in
            let notifications = DistributedNotificationCenter.default()
                .notifications(named: Notification.Name("com.apple.Music.playerInfo"))
            for await notification in notifications {
                guard let event = Self.event(from: notification.userInfo) else { continue }
                await self?.publish(event)
            }
        }
    }

    func stop() {
        observer?.cancel()
        observer = nil
    }

    // MARK: Commands

    /// Launches Music.app if needed, plays the track, then moves to `position`. Music.app ignores a
    /// position set while it is still loading the track, so a start past the beginning waits (up to
    /// `startWaitTenths` tenths of a second) until Music.app is playing that track before seeking.
    func play(_ ref: MusicTrackRef, from position: Double) async throws {
        try await scripts.launchMusicIfNeeded()
        let id = AppleScriptText.literal(ref.persistentIDHex)
        let seek = position < Self.startSeekThreshold ? "" : """
                repeat \(Self.startWaitTenths) times
                    if player state is playing and persistent ID of current track is \(id) then exit repeat
                    delay 0.1
                end repeat
                set player position to \(AppleScriptText.seconds(position))
            """
        _ = try await scripts.run(
            """
            tell application "Music"
                play (first track of library playlist 1 whose persistent ID is \(id))
            \(seek)
            end tell
            """, target: Self.bundleID)
    }

    /// A start this close to the beginning needs no seek.
    private static let startSeekThreshold = 0.5
    private static let startWaitTenths = 20

    func setPosition(_ position: Double) async throws {
        _ = try await scripts.run(
            "tell application \"Music\" to set player position to \(AppleScriptText.seconds(position))",
            target: Self.bundleID)
    }

    func pause() async throws { try await command("pause") }
    func resume() async throws { try await command("play") }

    /// Which way Music.app moved going from the mirrored track to `new`, by their `index` in library
    /// playlist 1, the context a track played by `play` continues in. Unknown when either is missing.
    func direction(from mirroredHex: String, to newHex: String) async -> SkipDirection {
        let source = """
            tell application "Music"
                set a to index of (first track of library playlist 1 whose persistent ID is \(AppleScriptText.literal(mirroredHex)))
                set b to index of (first track of library playlist 1 whose persistent ID is \(AppleScriptText.literal(newHex)))
                return {a, b}
            end tell
            """
        do {
            let result = try await scripts.run(source, target: Self.bundleID)
            guard result.numberOfItems == 2, let mirrored = result.atIndex(1)?.int32Value,
                let new = result.atIndex(2)?.int32Value, mirrored != new
            else { return .unknown }
            return new > mirrored ? .forward : .backward
        } catch {
            Self.logger.info("skip direction unknown: \(String(describing: error), privacy: .public)")
            return .unknown
        }
    }

    /// Seconds left in the song Music.app is playing, read in one script so the two values agree; nil
    /// when Music.app is not playing. Passed as whole milliseconds to stay clear of locale number formats.
    func remaining() async throws -> Double? {
        let result = try await scripts.run(
            """
            tell application "Music"
                if player state is not playing then return -1
                return round (((duration of current track) - player position) * 1000)
            end tell
            """, target: Self.bundleID)
        let milliseconds = result.int32Value
        return milliseconds >= 0 ? Double(milliseconds) / 1000 : nil
    }

    /// Music.app's player position in seconds; nil when it is not playing. Whole milliseconds, as in `remaining()`.
    func position() async throws -> Double? {
        let result = try await scripts.run(
            """
            tell application "Music"
                if player state is not playing then return -1
                return round (player position * 1000)
            end tell
            """, target: Self.bundleID)
        let milliseconds = result.int32Value
        return milliseconds >= 0 ? Double(milliseconds) / 1000 : nil
    }

    /// Whether Music.app is stopped or not running; false when it cannot be asked.
    func isStopped() async -> Bool {
        do {
            return try await scripts.run(
                "tell application \"Music\" to return player state is stopped",
                target: Self.bundleID, cached: true
            ).booleanValue
        } catch ScriptError.notRunning {
            return true
        } catch {
            DiagnosticsLog.log("music stopped check failed: \(error)")
            return false
        }
    }

    func current() async throws -> Event {
        let result = try await scripts.run(
            """
            tell application "Music"
                set stateName to "stopped"
                if player state is playing then
                    set stateName to "playing"
                else if player state is paused then
                    set stateName to "paused"
                end if
                if stateName is "stopped" then return {stateName, ""}
                return {stateName, persistent ID of current track}
            end tell
            """, target: Self.bundleID, cached: true)
        let state = Self.state(from: result.atIndex(1)?.stringValue)
        let id = result.atIndex(2)?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        return Event(state: state, persistentIDHex: id)
    }

    // MARK: Helpers

    private func command(_ verb: String) async throws {
        _ = try await scripts.run("tell application \"Music\" to \(verb)", target: Self.bundleID, cached: true)
    }

    private func publish(_ event: Event) {
        continuation.yield(event)
    }

    private static func state(from text: String?) -> PlaybackState {
        switch text?.lowercased() {
        case "playing": .playing
        case "paused": .paused
        default: .stopped
        }
    }

    /// `PersistentID` arrives as a signed number, so negative IDs convert by bit pattern.
    private static func event(from userInfo: [AnyHashable: Any]?) -> Event? {
        guard let userInfo, let name = userInfo["Player State"] as? String else { return nil }
        let id = (userInfo["PersistentID"] as? NSNumber).map {
            PlayParameters.persistentIDHex(fromSigned: $0.int64Value)
        }
        return Event(state: state(from: name), persistentIDHex: id)
    }
}
