import CrossplayCore
import MusicKit

/// Finds the Apple Music catalog song for a Spotify track: by ISRC when signed in to Spotify and the
/// ISRC is known, otherwise (or when that finds nothing) by the title search. The order and every
/// fallback live in `IsrcFallback`; this actor supplies the lookups.
actor CatalogMatcher {
    /// A track the queue read has not covered gets one single-track call, and this long to answer.
    static let isrcLookupLimit = Duration.milliseconds(1500)

    private let search: CatalogSearchMatcher
    private let index: IsrcIndex
    private let api: @Sendable () async -> SpotifyWebAPI?

    init(search: CatalogSearchMatcher, index: IsrcIndex, api: @escaping @Sendable () async -> SpotifyWebAPI?) {
        self.search = search
        self.index = index
        self.api = api
    }

    func match(_ track: SpotifyTrack) async throws -> Song? {
        let api = await api()
        let start = ContinuousClock.now
        let resolution = try await IsrcFallback.resolve(
            isrcLookup: {
                guard let api else { return .signedOut }
                return try await self.isrcAnswer(for: track, api: api)
            },
            catalogByISRC: { try await self.song(forISRC: $0, matching: track, start: start) },
            titleSearch: { try await self.search.match(track) })
        if let fallback = resolution.fallback, fallback != .signedOut {
            DiagnosticsLog.log("match isrc: \(track.id) used the title search: \(fallback)")
        }
        return resolution.value
    }

    private func song(forISRC isrc: String, matching track: SpotifyTrack, start: ContinuousClock.Instant) async throws -> Song? {
        let songs: MusicItemCollection<Song>
        do {
            songs = try await MusicCatalogResourceRequest<Song>(matching: \.isrc, equalTo: isrc).response().items
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SpotifyAPIError.transport(error.localizedDescription)
        }
        let candidates = songs.compactMap { song in
            song.duration.map {
                CatalogCandidate(
                    catalogID: song.id.rawValue, title: song.title, artist: song.artistName,
                    album: song.albumTitle ?? "", durationSeconds: $0)
            }
        }
        let best = IsrcPick.best(for: track, among: candidates)
        let song = best.flatMap { best in songs.first { $0.id.rawValue == best.catalogID } }
        DiagnosticsLog.log("match isrc: \(track.id) \(isrc) -> \(song?.id.rawValue ?? "none") in \(DiagnosticsLog.elapsed(since: start))")
        return song
    }

    private func isrcAnswer(for track: SpotifyTrack, api: SpotifyWebAPI) async throws -> IsrcAnswer {
        if let known = await index.isrc(for: track.id) { return .isrc(known) }
        let found = try await LibraryMatcher.within(Self.isrcLookupLimit) { try await api.isrc(forTrackID: track.id) }
        guard let answer = found else { return .timedOut }
        guard let isrc = answer else { return .noISRC }
        await index.record(spotifyID: track.id, isrc: isrc)
        return .isrc(isrc)
    }
}
