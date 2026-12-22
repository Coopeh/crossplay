import CrossplayCore

/// The ISRCs Spotify's queue and track endpoints have told us, by Spotify track ID. Bounded: the
/// oldest entry goes first.
actor IsrcIndex {
    static let capacity = 500

    private var isrcs: [String: String] = [:]
    private var order: [String] = []

    func isrc(for spotifyID: String) -> String? {
        isrcs[spotifyID]
    }

    func record(spotifyID: String, isrc: String) {
        if isrcs.updateValue(isrc, forKey: spotifyID) == nil { order.append(spotifyID) }
        while order.count > Self.capacity { isrcs[order.removeFirst()] = nil }
    }

    /// Every ISRC in a queue read, the current track's included.
    func record(_ queue: SpotifyQueue) {
        for track in [queue.current].compactMap({ $0 }) + queue.upcoming {
            if let isrc = track.isrc { record(spotifyID: track.spotifyID, isrc: isrc) }
        }
    }
}
