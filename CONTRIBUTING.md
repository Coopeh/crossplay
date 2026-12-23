# Contributing to Crossplay

Bug reports and pull requests are welcome. Crossplay is maintained by one person in spare time, so a reply can take a while.

## Reporting a bug

Use the [bug report form](https://github.com/Coopeh/crossplay/issues/new?template=bug_report.yml). The diagnostics log helps most, but it lists the songs you played, so remove anything you do not want to be public.

Report a security problem [privately](https://github.com/Coopeh/crossplay/security/advisories/new).

## Before you write code

Open an issue first for anything larger than a small fix, so you do not spend time on a change that will not be merged. [docs/design.md](docs/design.md) records why Crossplay works the way it does, and the [Limits](README.md#limits) section of the README lists behaviour that is already known.

## Building and testing

Follow [Building from source](README.md#building-from-source) in the README. To run the app under your own team you also need your own bundle identifier and an App ID with MusicKit: see [Forks](docs/signing.md#7-forks). Leave those identifier changes out of your pull request.

You can check that the app compiles without an Apple Developer account:

```sh
xcodegen generate
xcodebuild build -project Crossplay.xcodeproj -scheme Crossplay \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

A build made that way cannot use Apple Music, so it does not mirror anything.

The unit tests need no account either:

```sh
cd CrossplayCore && swift test
```

## Pull requests

- Keep each pull request to one change, and say what you tested by hand. Playback between Spotify and Music.app cannot be covered by the unit tests.
- Put logic that does not need the app bundle in `CrossplayCore`, with tests. A bug fix there needs a test that fails without it.
- Update `README.md` or `docs/design.md` when behaviour changes.

Contributions are released under the [MIT licence](LICENSE).
