# Releasing

Signed releases come from `scripts/release.sh`. The Release workflow runs it on an Instabox Mac runner; you can also run it on a Mac that has the Developer ID Application certificate for Jason Holt Digital, LLC (Y5X2KD296P) in its keychain.

## Cut a release

1. Set `CFBundleShortVersionString` and increase `CFBundleVersion` in `Info.plist`, then merge to `main`.
2. Tag and push: `git tag v0.4.0 && git push origin v0.4.0`.
3. The Release workflow builds, signs, notarizes and staples the app and the DMG, then creates a **draft** GitHub release with `EvniaOSS-<version>.dmg` and `SHA256SUMS.txt`. It fails if the tag doesn't match `Info.plist`.
4. Review the draft on GitHub, edit the notes, then publish it.

To rebuild an existing tag, run the Release workflow from the Actions tab with that tag. Delete the old draft first, because `gh release create` refuses a duplicate.

### Repository secrets

| Secret | Contents |
|---|---|
| `MACOS_DEVELOPER_ID_CERT_P12` | Base64 of a .p12 export of the Developer ID Application certificate and its private key |
| `MACOS_DEVELOPER_ID_CERT_PASSWORD` | The .p12 export password |
| `APP_STORE_CONNECT_NOTARY_KEY_ID` | App Store Connect API key ID |
| `APP_STORE_CONNECT_NOTARY_ISSUER_ID` | App Store Connect issuer ID |
| `APP_STORE_CONNECT_NOTARY_KEY` | Contents of the matching `AuthKey_<id>.p8` |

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

Leave out `--release …` to build without touching GitHub. Instead of `NOTARY_PROFILE` you can set `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY_PATH`; `SIGN_IDENTITY` overrides the signing identity.

## What the script does

It refuses to run with uncommitted changes, then:

1. Runs the simulated test suite and builds the release app with `build-app.sh` (warnings are errors).
2. Signs it with the Developer ID, hardened runtime and a secure timestamp.
3. Notarizes the app and staples the ticket.
4. Packs it into `EvniaOSS-<version>.dmg` with an Applications shortcut, then signs, notarizes and staples the DMG.
5. Checks both with `spctl` and `stapler validate`.
6. Writes `SHA256SUMS.txt`.
7. With `--release`, creates a draft GitHub release for the existing tag `v<version>`.

Output goes to `dist/<version>/`, which git ignores.

## Pull requests

The CI workflow runs the simulated tests and an unsigned release build on an Instabox Mac runner. It uses no secrets.

## Screenshots

README images live in `docs/screenshots/`. Refresh them with:

```sh
sh scripts/capture-screenshots.sh --live     # menu panel from the running app (reads the monitor, never writes)
sh scripts/capture-screenshots.sh /tmp/shots # simulated panel, settings and All controls, no monitor access
```

Simulated captures carry a "Simulated display" badge, so prefer live ones for the README. Menus inside the panel (SmartImage, Ambiglow effects) and the All controls window still need opening by hand or with cua-driver; open them only, never change a control, and check each image for private information before committing.
