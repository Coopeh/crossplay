<div align="center">

<img src="docs/logo.png" width="144" alt="">

# Crossplay

Control playback in Spotify. Hear it from Apple Music.

[![CI](https://github.com/Coopeh/crossplay/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Coopeh/crossplay/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/Coopeh/crossplay?label=release)](https://github.com/Coopeh/crossplay/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/Coopeh/crossplay/total?label=downloads)](https://github.com/Coopeh/crossplay/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://www.swift.org)
[![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](#requirements)
[![MIT licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

[![GitHub stars](https://img.shields.io/github/stars/Coopeh/crossplay?style=flat&logo=github&label=stars)](https://github.com/Coopeh/crossplay/stargazers)
[![Mastodon](https://img.shields.io/badge/Mastodon-%40coopeh-6364FF?logo=mastodon&logoColor=white)](https://infosec.exchange/@coopeh)
[![LinkedIn](https://img.shields.io/badge/LinkedIn-Ed%20Cooper-0A66C2)](https://www.linkedin.com/in/edcoopr/)
[![Website](https://img.shields.io/badge/web-ed.gs-555555)](https://ed.gs)

[Download](https://github.com/Coopeh/crossplay/releases/latest) · [Documentation](https://github.com/Coopeh/crossplay/wiki) · [Report a bug](https://github.com/Coopeh/crossplay/issues/new?template=bug_report.yml)

</div>

Crossplay is a macOS menu bar app that mirrors Spotify playback into Apple Music. While the mirror is on, pressing play in Spotify plays the same recording in Music.app, so its lossless, Hi-Res and Dolby Atmos settings apply. Spotify keeps running muted as the remote and queue.

## Why

Apple Music sounds better to me, but Spotify's app and playlists are far better than Music.app's. Crossplay gives me both: I browse, queue and control everything in Spotify, and what I hear comes from Apple Music.

## Requirements

- macOS 26 or later.
- An Apple Music subscription, signed in to Music.app, with Sync Library on.
- The Spotify desktop app. Spotify sign-in (optional, below) also needs Spotify Premium.

## Install

Download `Crossplay-<version>.dmg` from the repository's GitHub Releases, open it and drag Crossplay to Applications. The app is signed and notarised, so it opens without a Gatekeeper warning.

## Set up

1. In Music.app, open Settings, General and turn on Sync Library. Crossplay adds songs to your library, and without Sync Library they never reach Music.app. Your lossless and Dolby Atmos choices live in Music.app's Settings, Playback, and Crossplay plays through them.
2. In Spotify, open Settings, Playback and turn off Crossfade songs (and Automix, if your version shows it). Crossplay follows Spotify's track changes, and a crossfade blurs where one song ends.
3. Open Crossplay. It lives in the menu bar as a music note and has no Dock icon. Turn on "Mirror Spotify to Apple Music".
4. Allow the prompts: Apple Music access, then Automation for Spotify and for Music. If you denied one, the menu has a button to open the right System Settings pane.
5. Press play in Spotify. The menu shows the current song and what Crossplay is doing with it. Here the song is new to the library, so Spotify plays it while Apple Music adds it:

   <img src="docs/menu.png" width="418" alt="The Crossplay menu: the mirror is on, and the status reads Playing in Spotify: Apple Music is still adding the song">

Optional: turn on Open at login in Settings (Cmd-comma from the menu); macOS may ask you to allow it in System Settings, Login Items. To start queued songs with no gap and match the exact recording, sign in to Spotify (below).

If Sync Library is off or the account has no Apple Music subscription, the menu says so.

## What works

With the mirror on, playing a song in Spotify plays the same recording in Music.app and mutes Spotify, which stays the remote and queue. Each song starts cleanly: Spotify pauses while Music.app starts the song, then plays on muted. A song that is not in your library is added to it and to a "Spotify Mirror" playlist first, which can take several seconds of silence; after 10 seconds Spotify plays it instead. Songs in your library, and songs matched before, start within about a second. At the end of a song Music.app plays it out before the next one starts, and Crossplay moves Music.app back into step if it drifts more than 3 seconds from Spotify. Pausing, resuming, skipping forward, seeking and repeat-one in Spotify (including from a phone acting as remote) follow in Music.app, and pausing or skipping forward from Music.app (media keys, AirPods, Control Center) is sent back to Spotify. When Spotify plays to a Spotify Connect device, or a song has no match, Crossplay leaves Spotify audible. Turning the mirror off or quitting restores Spotify's volume and pauses Music.app, and if Crossplay crashes while Spotify is muted, the volume comes back the next time Crossplay or Spotify starts.

## Limits

- Crossplay mirrors only while Spotify plays on this Mac. On a Spotify Connect device Spotify stays audible and Music.app stays silent.
- Gapless albums get a short gap at each track change.
- Spotify keeps streaming its own audio while muted.
- A song new to your library takes a few seconds before Music.app can play it, so its start waits in silence.
- Skip back in Music.app restarts the current song when it is more than a few seconds in, and Crossplay does not forward that to Spotify.
- Without Spotify sign-in, a title search can pick a different version of a song when titles and lengths coincide.
- Songs you skip after they have been added stay in your library and the "Spotify Mirror" playlist. Crossplay never removes anything.

## Spotify sign-in (optional)

Signing in to Spotify makes queued songs start at once and picks the exact recording by its ISRC instead of by a title search when a song is neither remembered nor already in your library. Without it, Crossplay behaves as before.

1. Open Settings from the menu bar icon (Cmd-comma), open "How to set up" and choose "Open Spotify Developer Dashboard".
2. Create an app. Add the redirect URI `crossplay://callback` (the guide has a Copy button) and tick Web API.
3. Save, copy the Client ID into the Client ID field in Settings, and choose "Sign in to Spotify".

The app's owner needs Spotify Premium, and a Personal-tier app allows up to 5 users, so each person creates their own. Crossplay asks for the `user-read-playback-state` scope only, which lets it read your playback queue. The tokens are kept in the macOS Keychain and there is no client secret. With a queue read, Crossplay matches the next 3 songs ahead of time and starts them in Music.app with no gap. Songs not yet in your library are added only after the current song has played 10 seconds, so songs you skip without hearing can still end up in your library and in the "Spotify Mirror" playlist.

## Building from source

```sh
brew install xcodegen
xcodegen generate
open Crossplay.xcodeproj
```

Run the Crossplay scheme in Xcode. The project signs with a team, so set your own `DEVELOPMENT_TEAM` in `project.yml`. Run the unit tests with `cd CrossplayCore && swift test`.

## Building a release

`scripts/release.sh` builds, signs, notarises and packages Crossplay as a DMG. Set up signing and notarisation first: [docs/signing.md](docs/signing.md).

Pushing a `v*` tag builds and publishes the release from GitHub Actions once the repository is public: see [Releasing from GitHub Actions](docs/signing.md#8-releasing-from-github-actions).

## App icon

The icon is an Icon Composer file, `Crossplay/AppIcon.icon`: a blue gradient fill with the cyan and white strands as separate layers, which macOS 26 renders with Liquid Glass and its dark, clear and tinted variants. Open it in Icon Composer (Xcode, Open Developer Tool) to change it.

## Troubleshooting

Crossplay writes a diagnostics log to `~/Library/Logs/Crossplay/crossplay.log` (rotated to `crossplay.log.1` at 1 MB); open it from the menu with "Reveal diagnostics log".

The design is in [docs/design.md](docs/design.md). To report a bug or send a change, see [CONTRIBUTING.md](CONTRIBUTING.md).
