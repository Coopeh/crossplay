import CrossplayCore
import Foundation

/// Finds a Spotify track among the songs already in Music.app's library, so a song the user owns
/// starts without a catalog search or any staging.
actor LibraryMatcher {
    /// A lookup that takes longer is a miss, so a slow library never holds up the catalog path.
    static let lookupLimit = Duration.milliseconds(1500)

    private let scripts: ScriptRunner

    init(scripts: ScriptRunner) {
        self.scripts = scripts
    }

    /// `match`, where a failed lookup is a miss and only cancellation throws.
    func matchOrMiss(_ track: SpotifyTrack) async throws -> MusicTrackRef? {
        do {
            return try await match(track)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            DiagnosticsLog.log("library match failed: \(track.id): \(error); using the catalog search")
            return nil
        }
    }

    /// The library track that is the same recording as `track`, or nil. Throws on a script failure,
    /// which the caller treats as a miss.
    func match(_ track: SpotifyTrack) async throws -> MusicTrackRef? {
        let title = LibraryQuery.title(track.title)
        let artist = LibraryQuery.artist(track.artist)
        // A `contains ""` clause matches the whole library.
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        let start = ContinuousClock.now
        let source = Self.source(title: title, artist: artist)
        // Waiting for the runner, and for Music.app to launch, counts toward the limit.
        let rows = try await Self.within(Self.lookupLimit) { [scripts] in
            try await scripts.launchMusicIfNeeded()
            return Self.rows(from: try await scripts.run(source, target: ScriptRunner.musicBundleID))
        }
        guard let rows else {
            DiagnosticsLog.log("library match: \(track.id) lookup \"\(title)\" / \"\(artist)\" gave up after \(DiagnosticsLog.elapsed(since: start))")
            return nil
        }
        let best = LibraryQuery.best(for: track, among: rows)
        DiagnosticsLog.log("library match: \(track.id) lookup \"\(title)\" / \"\(artist)\" \(rows.count) rows -> \(best?.catalogID ?? "no match") in \(DiagnosticsLog.elapsed(since: start))")
        return best.map { MusicTrackRef(persistentIDHex: $0.catalogID, durationSeconds: $0.durationSeconds) }
    }

    /// The media kind and cloud status are read per row, not in the `whose` clause: Music.app answers a
    /// `whose` on them an order of magnitude slower than a read of the few rows that match by name.
    private static func source(title: String, artist: String) -> String {
        """
        tell application "Music"
            set out to {}
            repeat with t in (every track of library playlist 1 whose name contains \(AppleScriptText.literal(title)) and artist contains \(AppleScriptText.literal(artist)))
                set cs to cloud status of t
                if media kind of t is song and \(LibraryScript.playable) then
                    set end of out to {persistent ID of t, name of t, artist of t, album of t, duration of t}
                end if
            end repeat
            return out
        end tell
        """
    }

    /// The rows as candidates whose `catalogID` is the track's persistent ID.
    private static func rows(from result: NSAppleEventDescriptor) -> [CatalogCandidate] {
        guard result.numberOfItems > 0 else { return [] }
        return (1...result.numberOfItems).compactMap { index in
            guard let row = result.atIndex(index), row.numberOfItems == 5,
                let id = row.atIndex(1)?.stringValue
            else { return nil }
            return CatalogCandidate(
                catalogID: id.uppercased(), title: row.atIndex(2)?.stringValue ?? "",
                artist: row.atIndex(3)?.stringValue ?? "", album: row.atIndex(4)?.stringValue ?? "",
                durationSeconds: row.atIndex(5)?.doubleValue ?? 0)
        }
    }

    /// `work`'s result, or nil once `limit` has passed. A script already sent to Music.app cannot be
    /// recalled, so the caller stops waiting for it rather than for it to finish.
    static func within<T: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T? {
        let (outcomes, sink) = AsyncStream.makeStream(of: Result<T?, Error>.self)
        let worker = Task {
            do { sink.yield(.success(.some(try await work()))) } catch { sink.yield(.failure(error)) }
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            sink.yield(.success(nil))
        }
        defer {
            worker.cancel()
            timer.cancel()
            sink.finish()
        }
        for await outcome in outcomes { return try outcome.get() }
        throw CancellationError()
    }
}
