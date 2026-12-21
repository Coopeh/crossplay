# Crossplay

Crossplay is a macOS menu bar app that mirrors Spotify playback into Apple Music. While the mirror is on, pressing play in Spotify plays the same recording in Music.app, so its lossless, Hi-Res and Dolby Atmos settings apply. Spotify keeps running muted as the remote and queue.

Status: early development.

## Build

```sh
brew install xcodegen
xcodegen generate
open Crossplay.xcodeproj
```

The design is in [docs/design.md](docs/design.md).
