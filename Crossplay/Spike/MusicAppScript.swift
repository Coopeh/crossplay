import AppKit
import Foundation

struct AppleScriptFailure: Error, CustomStringConvertible {
    let number: Int
    let message: String
    var description: String { "AppleScript error \(number): \(message)" }
}

/// Runs AppleScript against Music on a dedicated serial actor, never the main thread.
/// Temporary until ED-1158.
actor MusicAppScript {
    static let shared = MusicAppScript()
    private static let bundleID = "com.apple.Music"

    /// Runs `source` and returns the result as a string. For the spike only, launches Music if it is not running.
    func run(_ source: String) async throws -> String {
        try await ensureMusicRunning()
        return try execute(source)
    }

    private func ensureMusicRunning() async throws {
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: Self.bundleID)
        if !running.isEmpty { return }
        await SpikeLog.shared.write("Music is not running; launching it (spike only)")
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: Self.bundleID)
        else { throw AppleScriptFailure(number: -1, message: "Music.app not found") }
        _ = try await NSWorkspace.shared.openApplication(
            at: url, configuration: NSWorkspace.OpenConfiguration())
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(250))
            if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty {
                return
            }
        }
        throw AppleScriptFailure(number: -2, message: "Music did not start within 10 s")
    }

    private func execute(_ source: String) throws -> String {
        guard let script = NSAppleScript(source: source) else {
            throw AppleScriptFailure(number: -3, message: "script did not compile")
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            throw AppleScriptFailure(
                number: (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0,
                message: (errorInfo[NSAppleScript.errorMessage] as? String) ?? "unknown")
        }
        return Self.render(descriptor)
    }

    /// Flattens a descriptor (including lists and records) to readable text.
    private static func render(_ d: NSAppleEventDescriptor) -> String {
        if d.numberOfItems > 0, d.descriptorType == typeAEList {
            let items = (1...d.numberOfItems).compactMap { d.atIndex($0) }.map(render)
            return "{" + items.joined(separator: ", ") + "}"
        }
        return d.stringValue ?? String(describing: d)
    }
}
