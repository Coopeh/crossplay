# Crossplay

Crossplay is a macOS menu bar app that mirrors Spotify playback into Apple Music. While the mirror is on, pressing play in Spotify plays the same recording in Music.app, so its lossless, Hi-Res and Dolby Atmos settings apply. Spotify keeps running muted as the remote and queue.

## What works

With the mirror on, playing a song in Spotify plays the same recording in Music.app and mutes Spotify, which stays the remote and queue. Each song starts cleanly: Spotify pauses while Music.app starts the song, then plays on muted. A song that is not in your library is added to it and to a "Spotify Mirror" playlist first, which can take several seconds of silence; after 10 seconds Spotify plays it instead. Songs in your library, and songs matched before, start within about a second. Pausing, resuming, skipping forward, seeking and repeat-one in Spotify (including from a phone acting as remote) follow in Music.app, and pausing or skipping forward from Music.app (media keys, AirPods, Control Center) is sent back to Spotify. When Spotify plays to a Spotify Connect device, or a song has no match, Crossplay leaves Spotify audible. Turning the mirror off or quitting restores Spotify's volume and pauses Music.app.

Not built yet: recovery of Spotify's volume after a crash, Spotify ISRC matching, the Settings window, launch at login and the Sync Library check.

## Try it

You need macOS 26, an Apple Music subscription with Sync Library on, and the Spotify desktop app.

```sh
brew install xcodegen
xcodegen generate
open Crossplay.xcodeproj
```

Run the Crossplay scheme in Xcode (the project signs with a team, so set your own `DEVELOPMENT_TEAM` in `project.yml`). Click the music note in the menu bar, turn on "Mirror Spotify to Apple Music", and allow the Apple Music and Automation prompts. Then press play in Spotify. The menu shows the current song and its status.

Run the unit tests with `cd CrossplayCore && swift test`.

## Building a release

`scripts/release.sh` builds, signs, notarises and packages Crossplay as a DMG. Set up signing and notarisation first: [docs/signing.md](docs/signing.md).

Pushing a `v*` tag builds and publishes the release from GitHub Actions once the repository is public: see [Releasing from GitHub Actions](docs/signing.md#8-releasing-from-github-actions).

## Troubleshooting

Crossplay writes a diagnostics log to `~/Library/Logs/Crossplay/crossplay.log` (rotated to `crossplay.log.1` at 1 MB); open it from the menu with "Reveal diagnostics log".

The design is in [docs/design.md](docs/design.md).
