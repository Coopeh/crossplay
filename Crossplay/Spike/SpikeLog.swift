import Foundation
import os

/// Appends timestamped lines to ~/Library/Logs/Crossplay/spike.log and os.Logger.
/// Temporary until ED-1158.
actor SpikeLog {
    static let shared = SpikeLog()

    nonisolated static let fileURL = FileManager.default
        .urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Crossplay/spike.log")

    private let logger = Logger(subsystem: "gs.ed.crossplay", category: "spike")
    private var handle: FileHandle?

    func write(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        let line = "\(Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) \(message)\n"
        do {
            try fileHandle().write(contentsOf: Data(line.utf8))
        } catch {
            logger.error("spike log file write failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func fileHandle() throws -> FileHandle {
        if let handle { return handle }
        let url = Self.fileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let opened = try FileHandle(forWritingTo: url)
        try opened.seekToEnd()
        handle = opened
        return opened
    }
}

/// Runs `body`, logs its duration in ms (and any thrown error), and rethrows.
func timed<T>(
    _ label: String, isolation: isolated (any Actor)? = #isolation,
    _ body: () async throws -> T
) async throws -> T {
    let start = ContinuousClock.now
    do {
        let value = try await body()
        await SpikeLog.shared.write("\(label): ok in \(elapsedMs(since: start)) ms")
        return value
    } catch {
        await SpikeLog.shared.write(
            "\(label): FAILED in \(elapsedMs(since: start)) ms: \(describe(error))")
        throw error
    }
}

func elapsedMs(since start: ContinuousClock.Instant) -> Int {
    let d = ContinuousClock.now - start
    return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
}

func describe(_ error: Error) -> String {
    let ns = error as NSError
    return "\(ns.domain) code \(ns.code): \(ns.localizedDescription) (\(String(describing: error)))"
}
