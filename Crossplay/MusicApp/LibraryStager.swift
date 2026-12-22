import CrossplayCore
import Foundation
import MusicKit
import os

enum StagingError: Error {
    case timedOut
}

/// Gets a catalog song into Music.app's library and returns the reference Music.app plays it by.
///
/// 1. Look the song up in the library through AppleScript (name and artist, then duration and album).
/// 2. If absent, add it through the Apple Music API, to the library and the "Spotify Mirror" playlist.
/// 3. Poll step 1 until Music.app sees it.
actor LibraryStager {
    private static let playlistName = "Spotify Mirror"
    private static let pollInterval = Duration.milliseconds(500)
    private static let pollTimeout = Duration.seconds(60)
    private static let durationTolerance = 2.0
    /// HTTP statuses the Apple Music API returned when a song was already in the playlist.
    private static let alreadyInPlaylistStatuses: Set<Int> = [500, 401]
    private static let logger = Logger(subsystem: "gs.ed.crossplay", category: "staging")

    private struct LibraryTrack {
        let persistentIDHex: String
        let album: String
        let durationSeconds: Double
    }

    /// The one `MusicLibraryRequest` allowed per `stage` call, however many polls find duplicates.
    private struct Disambiguation {
        var attempted = false
        var persistentIDHex: String?
    }

    private let scripts: ScriptRunner
    private var refs: [String: MusicTrackRef] = [:]
    /// The cloud library id (`p.…`) of the "Spotify Mirror" playlist, remembered across launches.
    private static let playlistIDKey = "spotifyMirrorPlaylistID"
    private var playlistID: String? = UserDefaults.standard.string(forKey: LibraryStager.playlistIDKey)
    private var playlistTask: Task<String, Error>?

    init(scripts: ScriptRunner) {
        self.scripts = scripts
    }

    /// Throws `CancellationError` instead of adding the song when `stillCurrent` reports false, so
    /// songs skipped while matching are never added to the library. `onAdding` runs just before the add.
    /// `waitTurn` runs before the first library lookup and before each poll, so a caller can hold back
    /// every Apple Event it causes.
    func stage(
        _ song: Song, onAdding: @Sendable () async -> Void, stillCurrent: @Sendable () async -> Bool,
        waitTurn: @Sendable () async throws -> Void = {}
    ) async throws -> MusicTrackRef {
        let catalogID = song.id.rawValue
        let start = ContinuousClock.now
        if let cached = refs[catalogID] {
            DiagnosticsLog.log("stage \(catalogID): ref cache hit")
            return cached
        }
        try await waitTurn()
        // The library lookup needs Music.app running; launch it hidden if the user has it closed.
        try await scripts.launchMusicIfNeeded()
        var disambiguation = Disambiguation()
        if let found = try await lookup(song, &disambiguation) {
            DiagnosticsLog.log("stage \(catalogID): already in library, \(found.persistentIDHex), \(DiagnosticsLog.elapsed(since: start))")
            return remember(found, for: catalogID)
        }

        let current = await stillCurrent()
        DiagnosticsLog.log("stage \(catalogID): not in library after \(DiagnosticsLog.elapsed(since: start)); stillCurrent=\(current)")
        guard current else { throw CancellationError() }
        await onAdding()
        try await addToLibrary(song)
        DiagnosticsLog.log("stage \(catalogID): added after \(DiagnosticsLog.elapsed(since: start)); polling")
        var polls = 0

        let deadline = ContinuousClock.now + Self.pollTimeout
        repeat {
            try Task.checkCancellation()
            try await Task.sleep(for: Self.pollInterval)
            try await waitTurn()
            polls += 1
            if let found = try await lookup(song, &disambiguation) {
                DiagnosticsLog.log("stage \(catalogID): visible after \(polls) polls, \(DiagnosticsLog.elapsed(since: start))")
                return remember(found, for: catalogID)
            }
        } while ContinuousClock.now < deadline
        DiagnosticsLog.log("stage \(catalogID): timed out after \(polls) polls, \(DiagnosticsLog.elapsed(since: start))")
        throw StagingError.timedOut
    }

    private func remember(_ ref: MusicTrackRef, for catalogID: String) -> MusicTrackRef {
        refs[catalogID] = ref
        return ref
    }

    // MARK: Lookup

    private func lookup(_ song: Song, _ disambiguation: inout Disambiguation) async throws -> MusicTrackRef? {
        let plausible = try await libraryTracks(named: song.title, by: song.artistName).filter {
            isPlausible($0, for: song)
        }
        switch plausible.count {
        case 0:
            return nil
        case 1:
            return ref(for: plausible[0])
        default:
            // Several library entries for one song: prefer the one MusicKit links to this catalog ID.
            if !disambiguation.attempted {
                disambiguation.attempted = true
                disambiguation.persistentIDHex = await linkedPersistentID(
                    for: song, among: Set(plausible.map(\.persistentIDHex)))
            }
            let chosen = plausible.first { $0.persistentIDHex == disambiguation.persistentIDHex } ?? plausible[0]
            return ref(for: chosen)
        }
    }

    private func isPlausible(_ track: LibraryTrack, for song: Song) -> Bool {
        if let duration = song.duration, abs(track.durationSeconds - duration) > Self.durationTolerance {
            return false
        }
        guard let album = song.albumTitle else { return true }
        return TextNormalizer.title(track.album) == TextNormalizer.title(album)
    }

    private func ref(for track: LibraryTrack) -> MusicTrackRef {
        MusicTrackRef(persistentIDHex: track.persistentIDHex, durationSeconds: track.durationSeconds)
    }

    private func libraryTracks(named title: String, by artist: String) async throws -> [LibraryTrack] {
        let source = """
            tell application "Music"
                set out to {}
                repeat with t in (every track of library playlist 1 whose name is \(AppleScriptText.literal(title)) and artist is \(AppleScriptText.literal(artist)))
                    set end of out to {persistent ID of t, album of t, duration of t}
                end repeat
                return out
            end tell
            """
        let result = try await scripts.run(source, target: ScriptRunner.musicBundleID)
        guard result.numberOfItems > 0 else { return [] }
        return (1...result.numberOfItems).compactMap { index in
            guard let row = result.atIndex(index), row.numberOfItems == 3,
                let id = row.atIndex(1)?.stringValue
            else { return nil }
            return LibraryTrack(
                persistentIDHex: id.uppercased(), album: row.atIndex(2)?.stringValue ?? "",
                durationSeconds: row.atIndex(3)?.doubleValue ?? 0)
        }
    }

    /// The persistent ID, among `candidates`, of the library song whose play parameters carry this catalog ID.
    private func linkedPersistentID(for song: Song, among candidates: Set<String>) async -> String? {
        do {
            var request = MusicLibraryRequest<Song>()
            request.filter(matching: \.title, equalTo: song.title)
            for item in try await request.response().items {
                guard let parameters = item.playParameters,
                    let parsed = CrossplayCore.PlayParameters(json: try JSONEncoder().encode(parameters)),
                    parsed.catalogID == song.id.rawValue,
                    let hex = parsed.persistentIDHex, candidates.contains(hex)
                else { continue }
                return hex
            }
        } catch {
            Self.logger.error("library disambiguation failed: \(String(describing: error), privacy: .public)")
        }
        return nil
    }

    // MARK: Add

    private func addToLibrary(_ song: Song) async throws {
        let id = song.id.rawValue
        let start = ContinuousClock.now
        try await AppleMusicLibraryAPI.addSong(id: id)
        DiagnosticsLog.log("stage \(id): library add ok in \(DiagnosticsLog.elapsed(since: start))")
        // The playlist is bookkeeping (and its first lookup pages every playlist), so it runs beside the
        // wait for the song to appear. A cancelled resolve does not cancel it.
        Task { await addToPlaylist(song, start: start) }
    }

    /// The playlist is bookkeeping: a failure here is logged and never fails the staging, which goes on
    /// to wait for the song in the library.
    private func addToPlaylist(_ song: Song, start: ContinuousClock.Instant) async {
        let id = song.id.rawValue
        do {
            try await addToMirrorPlaylist(id)
            DiagnosticsLog.log("stage \(id): playlist add ok after \(DiagnosticsLog.elapsed(since: start))")
        } catch is CancellationError {
            return
        } catch {
            // These statuses also come from a song the playlist already holds, so say so only when
            // Music.app confirms it.
            if case LibraryAPIError.http(let status) = error, Self.alreadyInPlaylistStatuses.contains(status),
                await playlistContains(song)
            {
                DiagnosticsLog.log("stage \(id): playlist add HTTP \(status); playlist already holds the song")
            } else if case LibraryAPIError.http(let status) = error {
                DiagnosticsLog.log("stage \(id): playlist add failed HTTP \(status); continuing")
            } else {
                DiagnosticsLog.log("stage \(id): playlist add failed: \(error); continuing")
            }
        }
    }

    /// A 404 means the remembered playlist is gone: forget it, look it up again once and retry.
    private func addToMirrorPlaylist(_ songID: String) async throws {
        do {
            try await AppleMusicLibraryAPI.addSong(id: songID, toPlaylist: try await mirrorPlaylistID())
        } catch LibraryAPIError.http(status: 404) {
            DiagnosticsLog.log("stage \(songID): playlist add HTTP 404; looking the playlist up again")
            playlistID = nil
            UserDefaults.standard.removeObject(forKey: Self.playlistIDKey)
            try await AppleMusicLibraryAPI.addSong(id: songID, toPlaylist: try await mirrorPlaylistID())
        }
    }

    private func playlistContains(_ song: Song) async -> Bool {
        let source = """
            tell application "Music"
                return exists (first track of user playlist \(AppleScriptText.literal(Self.playlistName)) whose name is \(AppleScriptText.literal(song.title)) and artist is \(AppleScriptText.literal(song.artistName)))
            end tell
            """
        do {
            return try await scripts.run(source, target: ScriptRunner.musicBundleID).booleanValue
        } catch {
            DiagnosticsLog.log("playlist membership check failed: \(error)")
            return false
        }
    }

    /// Concurrent stagings share one lookup-or-create task, so they cannot create two playlists.
    /// A failure clears the task so the next call retries.
    private func mirrorPlaylistID() async throws -> String {
        if let playlistID { return playlistID }
        let task = playlistTask ?? Task { try await Self.findOrCreatePlaylist() }
        playlistTask = task
        do {
            let id = try await task.value
            playlistID = id
            UserDefaults.standard.set(id, forKey: Self.playlistIDKey)
            playlistTask = nil
            return id
        } catch {
            playlistTask = nil
            throw error
        }
    }

    private static func findOrCreatePlaylist() async throws -> String {
        if let existing = try await AppleMusicLibraryAPI.findPlaylist(named: playlistName) { return existing }
        return try await AppleMusicLibraryAPI.createPlaylist(name: playlistName)
    }
}
