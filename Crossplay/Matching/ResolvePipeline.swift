import CrossplayCore

/// Turns a Spotify track into the Music.app track that plays it: a remembered match first, then a
/// preload already working on the song, then the library beside the catalog match, then staging.
///
/// The catalog match uses the song's ISRC when Spotify is signed in, so it decides only among catalog
/// results: a song that is remembered, preloaded or already in the library never reaches it.
struct ResolvePipeline: Sendable {
    let store: MatchStore
    let library: LibraryMatcher
    let catalog: CatalogMatcher
    let stager: LibraryStager
    let preloader: Preloader

    /// Nil when no match exists. `stillCurrent` is asked before anything is added to the library, and
    /// `onAdding` runs just before the add.
    func resolve(
        _ track: SpotifyTrack,
        stillCurrent: @escaping @Sendable () async -> Bool,
        onAdding: @escaping @Sendable () async -> Void
    ) async throws -> MusicTrackRef? {
        let start = ContinuousClock.now
        let token = await preloader.beginForeground()
        let ref: MusicTrackRef?
        do {
            ref = try await resolveHolding(track, start: start, stillCurrent: stillCurrent, onAdding: onAdding)
        } catch {
            await preloader.endForeground(token)
            throw error
        }
        await preloader.endForeground(token)
        return ref
    }

    private func resolveHolding(
        _ track: SpotifyTrack, start: ContinuousClock.Instant,
        stillCurrent: @escaping @Sendable () async -> Bool, onAdding: @escaping @Sendable () async -> Void
    ) async throws -> MusicTrackRef? {
        if let remembered = await store.ref(for: track.id) {
            DiagnosticsLog.log("match store hit: \(track.id) -> \(remembered.persistentIDHex) in \(DiagnosticsLog.elapsed(since: start))")
            return remembered
        }
        if let preloaded = try await preloader.join(track.id) {
            DiagnosticsLog.log("resolve: \(track.id) joined a preload in \(DiagnosticsLog.elapsed(since: start))")
            return preloaded
        }
        // The catalog match runs beside the library lookup so a library miss loses no time. It is not
        // awaited when the library answers, since a cancelled MusicKit request may take a while to stop.
        let catalogSearch = Task { try await catalog.match(track) }
        defer { catalogSearch.cancel() }
        if let local = try await library.matchOrMiss(track) {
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
}
