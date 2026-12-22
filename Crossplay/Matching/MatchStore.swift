import CrossplayCore
import Foundation

/// The matches Crossplay remembers across launches, in `~/Library/Application Support/Crossplay/matches.json`.
/// Only hits are stored. Writes wait up to `flushDelay` after a change so a burst of songs is one write,
/// and `flush` writes at once for shutdown.
actor MatchStore {
    private static let flushDelay = Duration.seconds(5)

    static let defaultFileURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Crossplay/matches.json")

    private let scripts: ScriptRunner
    private let fileURL: URL
    private var table: MatchTable
    private var dirty = false
    private var flushTask: Task<Void, Never>?

    init(scripts: ScriptRunner, fileURL: URL = MatchStore.defaultFileURL) {
        self.scripts = scripts
        self.fileURL = fileURL
        table = Self.load(fileURL)
    }

    /// The remembered match for a Spotify track, if Music.app still has the song and can play it. A
    /// song that is gone or unplayable is forgotten. When Music.app cannot be asked, the entry stays.
    func ref(for spotifyID: String) async -> MusicTrackRef? {
        guard let ref = table.ref(for: spotifyID) else { return nil }
        guard let playable = await isPlayable(ref) else { return nil }
        guard playable else {
            // The entry may have been replaced while Music.app was asked.
            if table.ref(for: spotifyID) == ref { remove(spotifyID: spotifyID) }
            DiagnosticsLog.log("match store: dropped \(spotifyID) -> \(ref.persistentIDHex), no longer playable in Music")
            return nil
        }
        table.touch(spotifyID: spotifyID, at: .now)
        markDirty()
        return ref
    }

    /// Whether a match is remembered, without asking Music.app whether it still plays.
    func contains(spotifyID: String) -> Bool {
        table.ref(for: spotifyID) != nil
    }

    /// The ids among `ids` that have a remembered match, without asking Music.app.
    func knownIDs(among ids: [String]) -> Set<String> {
        Set(ids.filter { table.ref(for: $0) != nil })
    }

    func record(spotifyID: String, ref: MusicTrackRef, catalogID: String?) {
        table.record(spotifyID: spotifyID, ref: ref, catalogID: catalogID, at: .now)
        markDirty()
    }

    func remove(spotifyID: String) {
        guard table.ref(for: spotifyID) != nil else { return }
        table.remove(spotifyID: spotifyID)
        markDirty()
    }

    /// Writes any unsaved change now.
    func flush() {
        flushTask?.cancel()
        flushTask = nil
        writeIfDirty()
    }

    // MARK: Music.app

    /// Whether the song exists in the library with a cloud status Music.app can play; nil when the
    /// question could not be asked.
    private func isPlayable(_ ref: MusicTrackRef) async -> Bool? {
        let id = AppleScriptText.literal(ref.persistentIDHex)
        let source = """
            tell application "Music"
                set found to (every track of library playlist 1 whose persistent ID is \(id))
                if (count of found) is 0 then return false
                set cs to cloud status of item 1 of found
                return \(LibraryScript.playable)
            end tell
            """
        do {
            try await scripts.launchMusicIfNeeded()
            return try await scripts.run(source, target: ScriptRunner.musicBundleID).booleanValue
        } catch {
            DiagnosticsLog.log("match store: could not check \(ref.persistentIDHex): \(error)")
            return nil
        }
    }

    // MARK: File

    /// A file that cannot be read as a match table is moved aside so the next write does not hide it.
    private static func load(_ url: URL) -> MatchTable {
        guard let data = try? Data(contentsOf: url) else { return MatchTable() }
        do {
            let table = try MatchTable.decode(data)
            DiagnosticsLog.log("match store: loaded \(table.count) matches")
            return table
        } catch {
            let aside = url.appendingPathExtension("bad")
            let manager = FileManager.default
            try? manager.removeItem(at: aside)
            let moved = (try? manager.moveItem(at: url, to: aside)) != nil
            DiagnosticsLog.log("match store: could not read \(url.lastPathComponent) (\(error)); \(moved ? "moved to \(aside.lastPathComponent)" : "left in place"), starting empty")
            return MatchTable()
        }
    }

    private func markDirty() {
        dirty = true
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: Self.flushDelay)
            guard !Task.isCancelled else { return }
            await self?.flushElapsed()
        }
    }

    private func flushElapsed() {
        flushTask = nil
        writeIfDirty()
    }

    private func writeIfDirty() {
        guard dirty else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try table.encoded().write(to: fileURL, options: .atomic)
            dirty = false
        } catch {
            DiagnosticsLog.log("match store: write failed: \(error)")
        }
    }
}
