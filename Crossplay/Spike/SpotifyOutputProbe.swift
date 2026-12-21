import CoreAudio
import Foundation

/// Core Audio per-process probe for Spotify output. Temporary until ED-1158.
enum SpotifyOutputProbe {
    static func run() async {
        let log = SpikeLog.shared
        await log.write("--- Probe Spotify audio output ---")
        do {
            let objects = try processObjects()
            await log.write("process objects: \(objects.count)")
            var found = false
            for object in objects {
                let bundle = (try? string(object, kAudioProcessPropertyBundleID)) ?? ""
                let pid: Int32? = try? scalar(object, kAudioProcessPropertyPID)
                guard bundle.hasPrefix("com.spotify.client") else { continue }
                found = true
                let output: UInt32? = try? scalar(object, kAudioProcessPropertyIsRunningOutput)
                let running: UInt32? = try? scalar(object, kAudioProcessPropertyIsRunning)
                await log.write("Spotify process object=\(object) bundle=\(bundle) pid=\(pid.map(String.init) ?? "?") isRunningOutput=\(output.map(String.init) ?? "error") isRunning=\(running.map(String.init) ?? "error")")
            }
            if !found { await log.write("Spotify process not found") }
        } catch {
            await log.write("probe failed: \(describe(error))")
        }
    }

    private struct CoreAudioFailure: Error { let status: OSStatus; let selector: AudioObjectPropertySelector }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() throws -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
        guard status == noErr else { throw CoreAudioFailure(status: status, selector: addr.mSelector) }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &list)
        guard status == noErr else { throw CoreAudioFailure(status: status, selector: addr.mSelector) }
        return list
    }

    private static func scalar<T: FixedWidthInteger>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector
    ) throws -> T {
        var addr = address(selector)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr else { throw CoreAudioFailure(status: status, selector: selector) }
        return value
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr, let value else { throw CoreAudioFailure(status: status, selector: selector) }
        return value.takeRetainedValue() as String
    }
}
