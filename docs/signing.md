# Signing and releasing Crossplay

This guide takes you from no Apple Developer account to a signed, notarised DMG. You do the first four sections once. After that, `scripts/release.sh` does the work.

Crossplay is not sandboxed and uses the Hardened Runtime. It ships outside the Mac App Store, so it is signed with a Developer ID certificate and notarised by Apple. Without notarisation, Gatekeeper refuses to open it.

## 1. Apple Developer Program and Xcode sign-in

1. Join the [Apple Developer Program](https://developer.apple.com/programs/). Membership costs money and approval can take a day or two.
2. Open Xcode, then Settings, Accounts, and add your Apple ID.
3. Select your team in the list. Note the Team ID (ten characters, shown in the account details). Crossplay's `project.yml` and `scripts/ExportOptions-DeveloperID.plist` use `6K6K2AM8QG`.

## 2. The App ID and MusicKit

Crossplay uses MusicKit, which needs an App ID with the MusicKit app service enabled.

1. In the developer portal, open Certificates, Identifiers & Profiles, then Identifiers.
2. Create (or open) an App ID with the explicit bundle identifier `gs.ed.crossplay`. Forks use their own identifier (see section 7).
3. Under App Services, tick MusicKit. You do not need a MusicKit key.

The app's entitlements include `com.apple.application-identifier` and `com.apple.developer.team-identifier`, so the signed app has to carry a provisioning profile. For a local release you do not create it by hand. The release script passes `-allowProvisioningUpdates` to `xcodebuild`, and Xcode fetches the Developer ID profile for the App ID using your signed-in account. CI uses a profile you create once and store as a secret (section 8).

If `DEVELOPER_ID_PROFILE_PATH` names a Developer ID `.provisionprofile` file, the script installs it and signs manually with it, and `xcodebuild` asks Apple to create nothing.

## 3. Developer ID Application certificate

Only the Account Holder of the team can create a Developer ID certificate.

1. In Xcode, open Settings, Accounts, select your team, and choose Manage Certificates.
2. Click the plus button and choose Developer ID Application.
3. Check that it is in your keychain:

   ```sh
   security find-identity -v -p codesigning
   ```

   The output should list `Developer ID Application: <your name> (<team ID>)`.

If you are not the Account Holder, ask them to create the certificate, export it as a `.p12` and send it to you securely, then import it into your login keychain.

## 4. App Store Connect API key for notarytool

`notarytool` needs credentials to submit builds to Apple. An App Store Connect API key is the simplest option.

1. In App Store Connect, open Users and Access, then Integrations, then Team Keys.
2. Generate a key with the Developer role.
3. Download the `.p8` file. Apple lets you download it once, so keep it somewhere safe and out of the repository.
4. Note the Key ID and the Issuer ID shown on the same page.
5. Store the credentials in your keychain under the profile name the script expects:

   ```sh
   xcrun notarytool store-credentials crossplay-notary \
     --key /path/to/AuthKey_XXXXXXXXXX.p8 \
     --key-id XXXXXXXXXX \
     --issuer 00000000-0000-0000-0000-000000000000
   ```

To use another profile name, set `NOTARY_PROFILE` when you run the script.

For CI, skip the keychain profile and set `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. When all three are set, the script passes them to `notarytool` and does not look for a notary profile. It also passes them to `xcodebuild`, unless `DEVELOPER_ID_PROFILE_PATH` is set. It still requires the Developer ID Application certificate in a keychain, because the DMG is signed with `codesign`.

## 5. Running the release

```sh
scripts/release.sh            # version from MARKETING_VERSION in project.yml
scripts/release.sh 1.2.0      # explicit version
```

The working tree must be clean. Set `ALLOW_DIRTY=1` to override. The script does these steps in order:

1. Preflight: checks the tools, the Developer ID identity, the notary credentials and the provisioning profile if `DEVELOPER_ID_PROFILE_PATH` is set, and stops with a message if one is wrong.
2. Runs `xcodegen generate`.
3. Archives the Release build to `build/release/Crossplay.xcarchive`. The build number is the git commit count.
4. Exports the archive with `scripts/ExportOptions-DeveloperID.plist` to `build/release/export`. With `DEVELOPER_ID_PROFILE_PATH` set, it uses a manual-signing copy of that file written to `build/release`.
5. Verifies the export: the code signature, the `application-identifier` entitlement and the Hardened Runtime flag.
6. Notarises the app (a zip is uploaded and the script waits for Apple's verdict), then staples the ticket to the app.
7. Builds `build/release/Crossplay-<version>.dmg` with the app and an `/Applications` shortcut, signs it, notarises it and staples it.
8. Runs the Gatekeeper and stapler checks on both and prints the DMG path and its SHA-256.

Notarisation usually takes minutes. The script waits for each of the two submissions.

For a local dry run without notarisation, use `scripts/release.sh --skip-notarize`. It builds and signs the DMG but Gatekeeper will reject it.

## 6. Troubleshooting

**"Unnotarized Developer ID" from Gatekeeper.** The app or DMG was signed but not notarised, or the ticket was not stapled. A build from `--skip-notarize` always shows this. Run the full script and check that `xcrun stapler validate` passes.

**notarytool reports "Invalid".** The script prints the notary log when this happens. To read it again, run `xcrun notarytool log <submission-id> --keychain-profile crossplay-notary`. The log lists each problem with a path and a message. Fix the named file and rebuild.

**Missing provisioning profile for MusicKit.** The export fails, or MusicKit requests fail at runtime with `developerTokenRequestFailed`. Check that the App ID has the MusicKit app service ticked, that Xcode is signed in to the team, and that the entitlements in `project.yml` still include `com.apple.application-identifier`. Then run the script again so `-allowProvisioningUpdates` can fetch the profile.

**No permission to create a "Developer ID" provisioning profile.** `xcodebuild -exportArchive` fails with `does not have permission to create "Developer ID" provisioning profiles` and `No profiles for 'gs.ed.crossplay' were found`. An App Store Connect API key with the Developer role cannot create this profile. Create it in the portal and set `DEVELOPER_ID_PROFILE_PATH` to the file, or in CI set the `DEVELOPER_ID_PROFILE_BASE64` secret (section 8).

**Hardened Runtime rejection.** Notarisation fails with a message that the executable does not have the Hardened Runtime enabled, or the script stops at the verification step. Check that `ENABLE_HARDENED_RUNTIME: YES` is set in `project.yml`, run `xcodegen generate`, and rebuild. `codesign -dv build/release/export/Crossplay.app` should show `flags=0x10000(runtime)`.

## 7. Forks

To build your own copy:

1. In `project.yml`, change `PRODUCT_BUNDLE_IDENTIFIER` (and `bundleIdPrefix`) and `DEVELOPMENT_TEAM` to your own values.
2. Change `teamID` in `scripts/ExportOptions-DeveloperID.plist` to your Team ID.
3. Create an App ID for your bundle identifier with the MusicKit app service, as in section 2.
4. Follow sections 3 to 5 with your own account.

## 8. Releasing from GitHub Actions

`.github/workflows/release.yml` builds, signs and notarises the DMG on a GitHub-hosted macOS runner and attaches it to a GitHub release.

The job runs only when the repository is public (`github.event.repository.visibility == 'public'`). The repository is private for now, and macOS runner minutes are billed on a private repository, so a tag push does nothing until then.

### Secrets

You add these six secrets yourself to the `release` environment (Settings, Environments, release, Environment secrets). Nothing in the workflow or an agent sets them. Do not add them as repository secrets, because a workflow on any branch can read those. The environment accepts only `main` and `v*` tags.

| Secret | How to make it |
|--------|----------------|
| `DEVELOPER_ID_P12_BASE64` | In Keychain Access, open My Certificates, right-click the Developer ID Application certificate, choose Export, and save a `.p12` with a password. Then run `base64 -i DeveloperID.p12 \| pbcopy` and paste the result. |
| `DEVELOPER_ID_P12_PASSWORD` | The password you set when exporting the `.p12`. |
| `DEVELOPER_ID_PROFILE_BASE64` | In the developer portal, open Profiles, click the plus button, choose Developer ID, select the App ID from section 2 and the same certificate as the `.p12`, then download the file. Run `base64 -i <file> \| pbcopy` and paste the result. |
| `ASC_KEY_P8_BASE64` | The App Store Connect API key from section 4: `base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy`. |
| `ASC_KEY_ID` | The Key ID shown next to the key. |
| `ASC_ISSUER_ID` | The Issuer ID shown on the Team Keys page. |

Delete the exported `.p12` once the secret is saved.

A profile is tied to the certificate it was made with. If you replace the certificate, create a new profile, then update `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD` and `DEVELOPER_ID_PROFILE_BASE64`.

### Releasing

```sh
git tag v1.0.0 && git push origin v1.0.0
```

A tag push builds version `1.0.0` (the tag without its `v`), creates the release `Crossplay 1.0.0` with generated notes and uploads the DMG. To test the pipeline without publishing, run the workflow by hand from the Actions tab and enter a version: a manual run builds and notarises but skips the release upload.
