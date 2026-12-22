/// The volume Crossplay sets Spotify back to after muting it.
public enum SpotifyVolume {
    public static let full = 100

    /// The saved volume, or full volume when the saved one is 0: restoring 0 would leave Spotify
    /// silent exactly when it is meant to be heard.
    public static func restoreTarget(saved: Int) -> Int {
        saved > 0 ? min(saved, full) : full
    }
}
