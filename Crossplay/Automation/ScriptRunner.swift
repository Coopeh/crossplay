import AppKit
import ApplicationServices
import Foundation

enum ScriptError: Error, Equatable, CustomStringConvertible {
    case notRunning(bundleID: String)
    case permissionDenied(bundleID: String)
    case compileFailed
    case launchFailed(bundleID: String)
    case failed(number: Int, message: String)

    var description: String {
        switch self {
        case .notRunning(let id): "\(id) is not running"
        case .permissionDenied(let id): "Automation access to \(id) is denied"
        case .compileFailed: "AppleScript did not compile"
        case .launchFailed(let id): "\(id) did not launch"
        case .failed(let number, let message): "AppleScript error \(number): \(message)"
        }
    }
}

enum AutomationPermission: Sendable, Equatable {
    case granted, denied, notDetermined, notRunning
}

/// Descriptors are read-only values once returned, so they cross isolation boundaries safely.
extension NSAppleEventDescriptor: @retroactive @unchecked Sendable {}

/// The single place AppleScript is sent from, off the main thread. It never launches Spotify.
actor ScriptRunner {
    static let musicBundleID = "com.apple.Music"
    static let spotifyBundleID = "com.spotify.client"
    private static let launchTimeout = Duration.seconds(10)
    private static let permissionDeniedNumber = -1743
    private static let appNotRunningNumber = -600

    private var compiled: [String: NSAppleScript] = [:]

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Runs `source` against `bundleID`. Pass `cached: true` only for static sources, which are
    /// compiled once and reused; scripts built from track data stay uncached so the cache stays bounded.
    func run(_ source: String, target bundleID: String, cached: Bool = false) throws -> NSAppleEventDescriptor {
        guard Self.isRunning(bundleID) else { throw ScriptError.notRunning(bundleID: bundleID) }
        let script = try script(for: source, cached: cached)
        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo { throw Self.map(errorInfo, bundleID: bundleID) }
        return result
    }

    /// Launches Music.app hidden without activating it, then waits for it to be running.
    func launchMusicIfNeeded() async throws {
        let bundleID = Self.musicBundleID
        if Self.isRunning(bundleID) { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw ScriptError.launchFailed(bundleID: bundleID)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        let deadline = ContinuousClock.now + Self.launchTimeout
        while !Self.isRunning(bundleID) {
            guard ContinuousClock.now < deadline else { throw ScriptError.launchFailed(bundleID: bundleID) }
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Reads the Automation grant for `bundleID`. With `ask`, shows the system prompt when undecided and
    /// blocks until answered, so it runs off the main thread.
    @concurrent
    nonisolated func permission(for bundleID: String, ask: Bool) async -> AutomationPermission {
        guard Self.isRunning(bundleID) else { return .notRunning }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let address = target.aeDesc else { return .notRunning }
        let status = AEDeterminePermissionToAutomateTarget(
            address, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        switch Int(status) {
        case Int(noErr): return .granted
        case Int(errAEEventWouldRequireUserConsent): return .notDetermined
        case Int(procNotFound): return .notRunning
        default: return .denied
        }
    }

    private func script(for source: String, cached: Bool) throws -> NSAppleScript {
        if cached, let existing = compiled[source] { return existing }
        guard let script = NSAppleScript(source: source) else { throw ScriptError.compileFailed }
        var errorInfo: NSDictionary?
        guard script.compileAndReturnError(&errorInfo) else {
            throw errorInfo.map { Self.map($0, bundleID: "") } ?? ScriptError.compileFailed
        }
        if cached { compiled[source] = script }
        return script
    }

    private static func map(_ info: NSDictionary, bundleID: String) -> ScriptError {
        let number = (info[NSAppleScript.errorNumber] as? Int) ?? 0
        if number == permissionDeniedNumber { return .permissionDenied(bundleID: bundleID) }
        if number == appNotRunningNumber { return .notRunning(bundleID: bundleID) }
        return .failed(number: number, message: (info[NSAppleScript.errorMessage] as? String) ?? "unknown")
    }
}
