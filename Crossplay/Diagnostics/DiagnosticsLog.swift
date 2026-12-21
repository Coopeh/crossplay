import Foundation
import os

/// Appends timestamped lines to `~/Library/Logs/Crossplay/crossplay.log`, rotating to `crossplay.log.1`
/// at 1 MB, and mirrors each line to `os.Logger`. Call `DiagnosticsLog.log` from anywhere: lines are
/// timestamped at the call and written in call order.
actor DiagnosticsLog {
    static let shared = DiagnosticsLog()

    nonisolated static let fileURL = FileManager.default
        .urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Crossplay/crossplay.log")

    private static let maxBytes = 1_000_000
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "diagnostics")

    private nonisolated let sink: AsyncStream<(Date, String)>.Continuation
    private var handle: FileHandle?
    private var bytes = 0

    private init() {
        let (stream, sink) = AsyncStream.makeStream(of: (Date, String).self, bufferingPolicy: .unbounded)
        self.sink = sink
        Task { await self.consume(stream) }
    }

    nonisolated static func log(_ message: String) {
        shared.sink.yield((Date.now, message))
    }

    /// Milliseconds since `start`, for timing lines.
    nonisolated static func elapsed(since start: ContinuousClock.Instant) -> String {
        let duration = ContinuousClock.now - start
        let ms = duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000
        return "\(ms) ms"
    }

    private func consume(_ stream: AsyncStream<(Date, String)>) async {
        for await (date, message) in stream { append(date, message) }
    }

    private func append(_ date: Date, _ message: String) {
        Self.logger.notice("\(message, privacy: .public)")
        let line = "\(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) \(message)\n"
        let data = Data(line.utf8)
        do {
            if bytes + data.count > Self.maxBytes { try rotate() }
            try fileHandle().write(contentsOf: data)
            bytes += data.count
        } catch {
            Self.logger.error("diagnostics log write failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func fileHandle() throws -> FileHandle {
        if let handle { return handle }
        let url = Self.fileURL
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: url.path) { manager.createFile(atPath: url.path, contents: nil) }
        let opened = try FileHandle(forWritingTo: url)
        bytes = Int(try opened.seekToEnd())
        handle = opened
        return opened
    }

    private func rotate() throws {
        // Whatever happens to the move, the next write opens a fresh file instead of retrying forever.
        defer {
            handle = nil
            bytes = 0
        }
        try handle?.close()
        let url = Self.fileURL
        let rotated = url.appendingPathExtension("1")
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return }
        if manager.fileExists(atPath: rotated.path) { try manager.removeItem(at: rotated) }
        try manager.moveItem(at: url, to: rotated)
    }
}
