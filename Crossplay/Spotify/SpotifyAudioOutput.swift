import CoreAudio
import Foundation
import os

/// Core Audio's view of whether Spotify is producing sound on this Mac. Spotify reads 1 while it plays
/// locally and 0 while it plays to a Connect device or is paused (see docs/design.md, Known limits).
///
/// `start` listens for changes to that property and calls `onChange` once a change has held for
/// `settleDelay`, because output begins a moment after playback does. All mutable state is confined
/// to `queue`.
final class SpotifyAudioOutput: @unchecked Sendable {
    static let settleDelay: TimeInterval = 1.5
    private static let bundlePrefix = "com.spotify.client"
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "audio")

    private struct Registration {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let queue = DispatchQueue(label: "gs.ed.crossplay.audio-output")
    private let onChange: @Sendable () -> Void
    private var systemListener: Registration?
    private var processListeners: [Registration] = []
    private var reported: Bool?
    private var candidate: Bool?
    private var pending: DispatchWorkItem?

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    /// Core Audio process objects belonging to Spotify, for logging and listener registration.
    static func spotifyProcessObjects() -> [AudioObjectID] {
        let objects = (try? processObjects()) ?? []
        return objects.filter { ((try? string($0, kAudioProcessPropertyBundleID)) ?? "").hasPrefix(bundlePrefix) }
    }

    /// Whether any Spotify process is producing output; nil when Spotify has no audio process object.
    static func isOutputActive() -> Bool? {
        guard let objects = try? processObjects() else { return nil }
        var found = false
        var active = false
        for object in objects {
            guard let bundle = try? string(object, kAudioProcessPropertyBundleID),
                bundle.hasPrefix(bundlePrefix)
            else { continue }
            found = true
            let output: UInt32? = try? scalar(object, kAudioProcessPropertyIsRunningOutput)
            if output == 1 { active = true }
        }
        return found ? active : nil
    }

    func start() {
        queue.async { [self] in
            guard systemListener == nil else { return }
            reported = Self.isOutputActive()
            DiagnosticsLog.log("audio start: reported=\(Self.text(reported)) spotifyProcessObjects=\(Self.spotifyProcessObjects())")
            var address = Self.address(kAudioHardwarePropertyProcessObjectList)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.processListChanged()
            }
            let status = AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
            if status == noErr {
                systemListener = Registration(
                    object: AudioObjectID(kAudioObjectSystemObject), address: address, block: block)
            } else {
                Self.logger.error("process list listener failed: \(status)")
            }
            registerProcessListeners()
        }
    }

    func stop() {
        queue.async { [self] in
            pending?.cancel()
            pending = nil
            unregister(&processListeners)
            if let systemListener { remove(systemListener) }
            systemListener = nil
        }
    }

    // MARK: Queue-confined

    private func processListChanged() {
        DiagnosticsLog.log("audio callback: process list changed; spotifyProcessObjects=\(Self.spotifyProcessObjects())")
        registerProcessListeners()
        evaluate(trigger: "process list")
    }

    /// Re-registers on every Spotify process object, since they come and go with Spotify's audio clients.
    private func registerProcessListeners() {
        unregister(&processListeners)
        guard let objects = try? Self.processObjects() else { return }
        for object in objects {
            guard let bundle = try? Self.string(object, kAudioProcessPropertyBundleID),
                bundle.hasPrefix(Self.bundlePrefix)
            else { continue }
            var address = Self.address(kAudioProcessPropertyIsRunningOutput)
            let block: AudioObjectPropertyListenerBlock = { [weak self] id, _ in
                DiagnosticsLog.log("audio callback: IsRunningOutput changed on object \(id)")
                self?.evaluate(trigger: "output property on \(id)")
            }
            let status = AudioObjectAddPropertyListenerBlock(object, &address, queue, block)
            DiagnosticsLog.log("audio listener on object \(object): status \(status)")
            if status == noErr {
                processListeners.append(Registration(object: object, address: address, block: block))
            } else {
                Self.logger.error("output listener failed: \(status)")
            }
        }
    }

    /// Reports the new value only after it has held for `settleDelay`.
    private func evaluate(trigger: String) {
        let value = Self.isOutputActive()
        let state = "value=\(Self.text(value)) candidate=\(Self.text(candidate)) reported=\(Self.text(reported)) pending=\(pending != nil)"
        if value == reported {
            DiagnosticsLog.log("audio evaluate (\(trigger)): \(state): matches reported, cancelling pending")
            pending?.cancel()
            pending = nil
            candidate = reported
            return
        }
        if pending != nil, value == candidate {
            DiagnosticsLog.log("audio evaluate (\(trigger)): \(state): already pending")
            return
        }
        DiagnosticsLog.log("audio evaluate (\(trigger)): \(state): settling for \(Self.settleDelay) s")
        pending?.cancel()
        candidate = value
        let work = DispatchWorkItem { [weak self] in self?.commit(value) }
        pending = work
        queue.asyncAfter(deadline: .now() + Self.settleDelay, execute: work)
    }

    private func commit(_ expected: Bool?) {
        pending = nil
        let current = Self.isOutputActive()
        guard current == expected, current != reported else {
            DiagnosticsLog.log("audio commit dropped: expected=\(Self.text(expected)) current=\(Self.text(current)) reported=\(Self.text(reported))")
            return
        }
        DiagnosticsLog.log("audio commit: reported \(Self.text(reported)) -> \(Self.text(current))")
        reported = current
        onChange()
    }

    private func unregister(_ registrations: inout [Registration]) {
        registrations.forEach(remove)
        registrations.removeAll()
    }

    private func remove(_ registration: Registration) {
        var address = registration.address
        AudioObjectRemovePropertyListenerBlock(registration.object, &address, queue, registration.block)
    }

    private static func text(_ value: Bool?) -> String {
        value.map(String.init) ?? "nil"
    }

    // MARK: Core Audio reads

    private struct CoreAudioFailure: Error { let status: OSStatus }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() throws -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
        guard status == noErr else { throw CoreAudioFailure(status: status) }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &list)
        guard status == noErr else { throw CoreAudioFailure(status: status) }
        return list
    }

    private static func scalar<T: FixedWidthInteger>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector
    ) throws -> T {
        var address = address(selector)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr else { throw CoreAudioFailure(status: status) }
        return value
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        guard status == noErr, let value else { throw CoreAudioFailure(status: status) }
        return value.takeRetainedValue() as String
    }
}
