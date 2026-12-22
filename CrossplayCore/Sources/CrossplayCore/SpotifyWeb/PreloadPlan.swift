/// Which queued songs to stage ahead of time.
public enum PreloadPlan {
    /// The first `limit` upcoming songs, once each, without the current one, minus those already `known`
    /// (remembered or in flight). `limit` counts queue positions, not songs staged, so a known song
    /// never lets the plan reach beyond the third queued song.
    public static func next(
        upcoming: [QueuedTrack], currentID: String?, known: Set<String>, limit: Int = 3
    ) -> [QueuedTrack] {
        var seen: Set<String> = currentID.map { [$0] } ?? []
        var plan: [QueuedTrack] = []
        for track in upcoming.prefix(limit) where seen.insert(track.spotifyID).inserted {
            if !known.contains(track.spotifyID) { plan.append(track) }
        }
        return plan
    }

    /// The in-flight preloads a new queue read cancels: those outside the window. The window alone
    /// decides, so a kept preload follows the latest current song and is never cancelled for a stale one.
    public static func cancelled(
        inFlight: Set<String>, upcoming: [QueuedTrack], currentID: String?, limit: Int = 3
    ) -> Set<String> {
        inFlight.subtracting(window(upcoming: upcoming, currentID: currentID, limit: limit))
    }

    /// The ids whose preloads stay running: the same window as `next`, before any filtering, plus the
    /// current song.
    public static func window(upcoming: [QueuedTrack], currentID: String?, limit: Int = 3) -> Set<String> {
        Set(upcoming.prefix(limit).map(\.spotifyID)).union(currentID.map { [$0] } ?? [])
    }
}
