/// AppleScript fragments the library lookups share.
enum LibraryScript {
    /// A condition on the track's `cloud status`, held in a variable named `cs`: Music.app can play
    /// the track. The names are from Music.app's scripting dictionary; `error` and `duplicate` clash
    /// with AppleScript words, so those two go by their codes.
    static let playable = """
        cs is not no longer available and cs is not ineligible and cs is not removed \
        and cs is not «constant eClSkErr» and cs is not «constant eClSkDup»
        """
}
