# Releasing

Signed releases come from `scripts/release.sh`. The Release workflow runs it on an Instabox Mac runner; you can also run it on a Mac that has the Developer ID Application certificate for Jason Holt Digital, LLC (Y5X2KD296P) in its keychain.

## Cut a release

1. Set `CFBundleShortVersionString` and increase `CFBundleVersion` in `Info.plist`, write the release notes in `docs/release-notes/<version>.md`, then merge to `main`. The notes go into the GitHub release and into the update alert.
2. Tag and push: `git tag v0.4.1 && git push origin v0.4.1`.
3. The Release workflow builds, signs, notarizes and staples the app and the DMG, then creates a **draft** GitHub release with `EvniaOSS-<version>.dmg`, `SHA256SUMS.txt` and `appcast.xml`. It fails if the tag doesn't match `Info.plist`.
4. Review the draft on GitHub, edit the notes, then publish it. Publishing is what ships the update: installed copies read the feed from the latest published release.

To rebuild an existing tag, run the Release workflow from the Actions tab with that tag. Delete the old draft first, because `gh release create` refuses a duplicate.

### Repository secrets

| Secret | Contents |
|---|---|
| `MACOS_DEVELOPER_ID_CERT_P12` | Base64 of a .p12 export of the Developer ID Application certificate and its private key |
| `MACOS_DEVELOPER_ID_CERT_PASSWORD` | The .p12 export password |
| `APP_STORE_CONNECT_NOTARY_KEY_ID` | App Store Connect API key ID |
| `APP_STORE_CONNECT_NOTARY_ISSUER_ID` | App Store Connect issuer ID |
| `APP_STORE_CONNECT_NOTARY_KEY` | Contents of the matching `AuthKey_<id>.p8` |
| `SPARKLE_ED_PRIVATE_KEY` | The Sparkle EdDSA private key, exported once with `generate_keys --account evniaoss -x <file>` |

The workflow uses the built-in `GITHUB_TOKEN` to create the draft release. No provisioning profile is needed: the app uses no restricted entitlements.

## Release from a Mac

Store notarization credentials in the keychain once:

```sh
xcrun notarytool store-credentials evniaoss-notary \
    --key /path/to/AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer <issuer-uuid>
```

Then, from a clean checkout of the tag:

```sh
NOTARY_PROFILE=evniaoss-notary sh scripts/release.sh --release Jason-Holt-Digital/EvniaOSS
```

The Sparkle feed is signed with the EdDSA key in your keychain under the account `evniaoss`; macOS may ask once to let `generate_appcast` use it. Set `SPARKLE_KEY_FILE` to sign with an exported key file instead.

Leave out `--release …` to build without touching GitHub. Instead of `NOTARY_PROFILE` you can set `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY_PATH`; `SIGN_IDENTITY` overrides the signing identity.

## What the script does

It refuses to run with uncommitted changes, then:

1. Runs the simulated test suite and builds the release app with `build-app.sh` (warnings are errors).
2. Signs Sparkle's helpers, then Sparkle.framework, then the app with the Developer ID, hardened runtime and a secure timestamp.
3. Notarizes the app and staples the ticket.
4. Packs it into `EvniaOSS-<version>.dmg` with an Applications shortcut, then signs, notarizes and staples the DMG.
5. Checks both with `spctl` and `stapler validate`.
6. Writes `SHA256SUMS.txt`, and `appcast.xml` with Sparkle's `generate_appcast`: one signed item whose download is the DMG on the `v<version>` release.
7. With `--release`, creates a draft GitHub release for the existing tag `v<version>`, or replaces the assets of that draft.

Output goes to `dist/<version>/`, which git ignores.

## Updates

EvniaOSS uses [Sparkle](https://sparkle-project.org) 2. The feed URL in `Info.plist` is `https://github.com/Jason-Holt-Digital/EvniaOSS/releases/latest/download/appcast.xml`, so the feed always comes from the newest published release; drafts and pre-releases are never offered. Every release must carry its own `appcast.xml`.

A Dependabot PR that raises Sparkle is a deliberate change, because ADR 0003 pins it to an exact version. Read Sparkle's release notes and check one update on the MacBook before releasing with it.

`SUPublicEDKey` in `Info.plist` must match the private key. Losing that key means shipping one release with a new public key that users install by hand, so keep the exported copy safe.

To test an update without publishing, build two copies with different versions, point `SUFeedURL` in the older copy at a local feed (for example `http://127.0.0.1:8765/appcast.xml` served by `python3 -m http.server`), and run `generate_appcast` on a folder holding the newer DMG.

## Pull requests

The CI workflow runs the simulated tests and an unsigned release build on an Instabox Mac runner. It uses no secrets.

## Screenshots

README images live in `docs/screenshots/`. Refresh them with:

```sh
sh scripts/capture-screenshots.sh --live     # menu panel from the running app (reads the monitor, never writes)
sh scripts/capture-screenshots.sh /tmp/shots # simulated panel, settings and All controls, no monitor access
```

Simulated captures carry a "Simulated display" badge, so prefer live ones for the README. Menus inside the panel (SmartImage, Ambiglow effects) and the All controls window still need opening by hand or with cua-driver; open them only, never change a control, and check each image for private information before committing.
