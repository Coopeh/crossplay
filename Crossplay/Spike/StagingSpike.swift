import Foundation
import MusicKit
import CrossplayCore

/// Menu actions for the library-staging spike. Temporary until ED-1158.
actor StagingSpike {
    static let shared = StagingSpike()
    private static let playlistName = "Spotify Mirror"
    private static let searchTerm = "Radiohead Weird Fishes Arpeggi"

    private var lastSong: Song?

    private func log(_ message: String) async { await SpikeLog.shared.write(message) }

    // MARK: 1. Authorize

    func authorize() async {
        await log("--- Authorize Apple Music ---")
        let start = ContinuousClock.now
        let status = await MusicAuthorization.request()
        await log("MusicAuthorization.request() -> \(status) in \(elapsedMs(since: start)) ms")
        do {
            let sub = try await timed("MusicSubscription.current") { try await MusicSubscription.current }
            await log("subscription canPlayCatalogContent=\(sub.canPlayCatalogContent) hasCloudLibraryEnabled=\(sub.hasCloudLibraryEnabled)")
        } catch {
            await log("subscription lookup error: \(describe(error))")
        }
    }

    // MARK: 2. Stage and play

    func stageAndPlay() async {
        await log("--- Stage and play test song ---")
        do {
            let song = try await findTestSong()
            lastSong = song
            await logSong(song)
            await checkLibraryViaMusicKit(song)
            await checkLibraryViaScript(song)
            let playlistID = try await findOrCreatePlaylist()
            await addToLibrary(song, playlistID: playlistID)
            try await waitForTrackAndPlay(song)
        } catch {
            await log("stageAndPlay aborted: \(describe(error))")
        }
    }

    private func findTestSong() async throws -> Song {
        try await timed("catalog search \"\(Self.searchTerm)\"") {
            var request = MusicCatalogSearchRequest(term: Self.searchTerm, types: [Song.self])
            request.limit = 5
            let response = try await request.response()
            guard let first = response.songs.first else {
                throw AppleScriptFailure(number: -10, message: "catalog search returned no songs")
            }
            return first
        }
    }

    private func logSong(_ song: Song) async {
        await log("song id=\(song.id.rawValue) title=\(song.title) artist=\(song.artistName) album=\(song.albumTitle ?? "-") duration=\(song.duration.map { String($0) } ?? "-") isrc=\(song.isrc ?? "-") url=\(song.url?.absoluteString ?? "-")")
    }

    private func checkLibraryViaMusicKit(_ song: Song) async {
        do {
            try await timed("library request by title") {
                var request = MusicLibraryRequest<Song>()
                request.filter(matching: \.title, equalTo: song.title)
                let response = try await request.response()
                await log("library song count for title: \(response.items.count)")
                for item in response.items {
                    await log("library song id=\(item.id.rawValue) title=\(item.title) artist=\(item.artistName) playParameters=\(Self.dump(item.playParameters))")
                    await log("library song full: \(String(describing: item))")
                }
            }
        } catch {
            await log("library request error: \(describe(error))")
        }
    }

    private static func dump(_ value: (some Encodable)?) -> String {
        guard let value else { return "nil" }
        if let data = try? JSONEncoder().encode(value), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: value)
    }

    private func checkLibraryViaScript(_ song: Song) async {
        let script = """
        tell application "Music"
            get {persistent ID, database ID, name, artist, album, duration} of (every track of library playlist 1 whose name is \(AppleScriptText.literal(song.title)) and artist is \(AppleScriptText.literal(song.artistName)))
        end tell
        """
        do {
            let result = try await timed("AppleScript library lookup") { try await MusicAppScript.shared.run(script) }
            await log("AppleScript library lookup result: \(result)")
        } catch {
            await log("AppleScript library lookup error: \(describe(error))")
        }
    }

    /// Returns the library playlist id. MusicKit's create is unavailable on macOS, so creation uses the REST API.
    private func findOrCreatePlaylist() async throws -> String {
        try await timed("find or create playlist \"\(Self.playlistName)\"") {
            var request = MusicLibraryRequest<Playlist>()
            request.filter(matching: \.name, equalTo: Self.playlistName)
            let response = try await request.response()
            if let existing = response.items.first {
                await log("playlist exists id=\(existing.id.rawValue)")
                return existing.id.rawValue
            }
            let created = try await AppleMusicLibraryAPI.createPlaylist(name: Self.playlistName)
            await log("playlist created id=\(created)")
            return created
        }
    }

    private func addToLibrary(_ song: Song, playlistID: String) async {
        let id = song.id.rawValue
        do {
            let status = try await timed("REST add song to library (MusicLibrary.add unavailable on macOS)") {
                try await AppleMusicLibraryAPI.addSong(id: id)
            }
            await log("add to library HTTP \(status)")
        } catch {
            await log("add to library error, continuing: \(describe(error))")
        }
        do {
            let status = try await timed("REST add song to playlist (MusicLibrary.add(_:to:) unavailable on macOS)") {
                try await AppleMusicLibraryAPI.addSong(id: id, toPlaylist: playlistID)
            }
            await log("add to playlist HTTP \(status)")
        } catch {
            await log("add to playlist error, continuing: \(describe(error))")
        }
    }

    private func waitForTrackAndPlay(_ song: Song) async throws {
        let title = AppleScriptText.literal(song.title)
        let artist = AppleScriptText.literal(song.artistName)
        let probe = """
        tell application "Music"
            return exists (first track of user playlist \(AppleScriptText.literal(Self.playlistName)) whose name is \(title) and artist is \(artist))
        end tell
        """
        let start = ContinuousClock.now
        var found = false
        while elapsedMs(since: start) < 90_000 {
            do {
                if try await MusicAppScript.shared.run(probe) == "true" { found = true; break }
            } catch {
                await log("poll error: \(describe(error))")
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard found else {
            await log("TIMEOUT: track not visible in Music playlist after \(elapsedMs(since: start)) ms")
            return
        }
        await log("track visible in Music playlist after \(elapsedMs(since: start)) ms")
        try await playAndReport(title: title, artist: artist)
    }

    private func playAndReport(title: String, artist: String) async throws {
        let play = """
        tell application "Music"
            play (first track of user playlist \(AppleScriptText.literal(Self.playlistName)) whose name is \(title) and artist is \(artist))
        end tell
        """
        _ = try await timed("AppleScript play") { try await MusicAppScript.shared.run(play) }
        try await Task.sleep(for: .seconds(2))
        await report("""
        tell application "Music"
            return {player state, name of current track, artist of current track, persistent ID of current track}
        end tell
        """, label: "state after play")
        await report("""
        tell application "Music" to return properties of current track
        """, label: "properties of current track")
    }

    private func report(_ script: String, label: String) async {
        do {
            await log("\(label): \(try await MusicAppScript.shared.run(script))")
        } catch {
            await log("\(label) error: \(describe(error))")
        }
    }

    // MARK: 3. Open location

    func tryOpenLocation() async {
        await log("--- Try open location ---")
        do {
            let song: Song
            if let lastSong { song = lastSong } else { song = try await findTestSong() }
            let storefront = await storefrontID()
            let url = "music://music.apple.com/\(storefront)/song/\(song.id.rawValue)"
            await log("open location \(url)")
            let script = "tell application \"Music\" to open location \(AppleScriptText.literal(url))"
            _ = try await timed("AppleScript open location") { try await MusicAppScript.shared.run(script) }
            try await Task.sleep(for: .seconds(3))
            await report("""
            tell application "Music"
                return {player state, name of current track}
            end tell
            """, label: "state after open location")
        } catch {
            await log("open location aborted: \(describe(error))")
        }
    }

    private func storefrontID() async -> String {
        do {
            return try await timed("storefront lookup") {
                let url = URL(string: "https://api.music.apple.com/v1/me/storefront")!
                let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
                let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
                guard let id = (object?["data"] as? [[String: Any]])?.first?["id"] as? String else {
                    throw AppleScriptFailure(number: -11, message: "no storefront id in response")
                }
                await log("storefront = \(id)")
                return id
            }
        } catch {
            await log("storefront lookup failed, falling back to gb")
            return "gb"
        }
    }
}
