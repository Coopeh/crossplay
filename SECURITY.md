# Security policy

## Supported versions

Security fixes go into the newest release on the [Releases page](https://github.com/Coopeh/crossplay/releases). Older versions do not get their own fixes, so update before you report a problem.

## Report a vulnerability

Please report it privately, not in a public issue or pull request:

1. Open the repository's [Security tab](https://github.com/Coopeh/crossplay/security) and choose "Report a vulnerability", or go straight to the [report form](https://github.com/Coopeh/crossplay/security/advisories/new).
2. Say which Crossplay and macOS versions you use, what an attacker could do, and how to reproduce it.

The report stays private between you and the maintainer until a fix is released, and you can be credited in the published advisory. Crossplay is maintained by one person in spare time, so there is no guaranteed response time.

`~/Library/Logs/Crossplay/crossplay.log` can help, but it lists the songs you played. Remove anything you would rather not share. Never include Spotify tokens.

## What is in scope

- The Spotify sign-in: the PKCE flow, the `crossplay://callback` redirect and the tokens stored in the Keychain.
- The AppleScript that Crossplay sends to Spotify and Music.app, including song titles or artist names that could change what a script does.
- The Apple Music and Spotify Web API requests.
- The signed DMG on the Releases page, and the workflow and scripts that build it.

Vulnerabilities in Spotify, Music.app or macOS belong with Spotify or Apple. Wrong matches, playback faults and other bugs without a security effect belong in a normal [issue](https://github.com/Coopeh/crossplay/issues).
