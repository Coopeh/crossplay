import CrossplayCore

/// Turns a Spotify track into the Music.app track that plays it: a remembered match first, then the
/// library, then the catalog search and staging.
struct ResolvePipeline: Sendable {
    let store: MatchStore
    let library: LibraryMatcher
    let catalog: CatalogSearchMatcher
    let stager: LibraryStager

    /// Nil when no match exists. `stillCurrent` is asked before anything is added to the library, and
    /// `onAdding` runs just before the add.
    func resolve(
        _ track: SpotifyTrack,
        stillCurrent: @escaping @Sendable () async -> Bool,
        onAdding: @escaping @Sendable () async -> Void
    ) async throws -> MusicTrackRef? {
        let start = ContinuousClock.now
        if let remembered = await store.ref(for: track.id) {
            DiagnosticsLog.log("match store hit: \(track.id) -> \(remembered.persistentIDHex) in \(DiagnosticsLog.elapsed(since: start))")
            return remembered
        }
        // The catalog search runs beside the library lookup so a library miss loses no time. It is not
        // awaited when the library answers, since a cancelled MusicKit request may take a while to stop.
        let catalogSearch = Task { try await catalog.match(track) }
        defer { catalogSearch.cancel() }
        if let local = try await libraryMatch(track) {
            await store.record(spotifyID: track.id, ref: local, catalogID: nil)
            DiagnosticsLog.log("resolve: \(track.id) matched in the library in \(DiagnosticsLog.elapsed(since: start))")
            return local
        }
        guard let song = try await catalogSearch.value else { return nil }
        guard await stillCurrent() else { throw CancellationError() }
        let ref = try await stager.stage(song, onAdding: onAdding, stillCurrent: stillCurrent)
        await store.record(spotifyID: track.id, ref: ref, catalogID: song.id.rawValue)
        return ref
    }

    /// A failed library lookup is a miss; only cancellation stops the resolve.
    private func libraryMatch(_ track: SpotifyTrack) async throws -> MusicTrackRef? {
        do {
            return try await library.match(track)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            DiagnosticsLog.log("library match failed: \(track.id): \(error); using the catalog search")
            return nil
        }
    }
}
