# Releasing

Releases are built locally on a Mac that has the Developer ID Application certificate for Jason Holt Digital, LLC (Y5X2KD296P) in its keychain.

## One-time setup

Store notarization credentials in the keychain, so they never live in the repository:

```sh
xcrun notarytool store-credentials evnia-notary \
    --key /path/to/AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer <issuer-uuid>
```

An app-specific password works too (`--apple-id`, `--team-id Y5X2KD296P`, `--password`).

Sign in to GitHub with `gh auth login` if you want the script to create the draft release.

## Cut a release

1. Set `CFBundleShortVersionString` and increase `CFBundleVersion` in `Info.plist`.
2. Commit, then tag and push: `git tag v0.4.0 && git push origin main v0.4.0`.
3. Run:

   ```sh
   NOTARY_PROFILE=evnia-notary sh scripts/release.sh --release OWNER/NAME
   ```

   Leave out `--release OWNER/NAME` to build without touching GitHub.

The script refuses to run with uncommitted changes. It then:

1. Runs the simulated test suite, then builds the release app with `build-app.sh` (warnings are errors).
2. Signs it with the Developer ID, hardened runtime and a secure timestamp.
3. Notarizes the app and staples the ticket.
4. Packs it into `Evnia-<version>.dmg` with an Applications shortcut, signs, notarizes and staples the DMG.
5. Checks both with `spctl` and `stapler validate`.
6. Writes `SHA256SUMS.txt`.
7. With `--release`, creates a **draft** GitHub release for the existing tag `v<version>` with the DMG and checksums attached.

Output goes to `dist/<version>/`, which git ignores. Review the draft on GitHub, edit the notes, then publish it.

`SIGN_IDENTITY` overrides the signing identity. Instead of `NOTARY_PROFILE` you can set `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY_PATH`.

## Screenshots

README images live in `docs/screenshots/`. Refresh them for a new version with:

```sh
sh scripts/capture-screenshots.sh --live     # menu panel from the running app (reads the monitor, never writes)
sh scripts/capture-screenshots.sh /tmp/shots # simulated panel, settings and All controls, no monitor access
```

Simulated captures carry a "Simulated display" badge, so prefer live ones for the README. Menus inside the panel (SmartImage, Ambiglow effects) and the All controls window still need opening by hand or with cua-driver; open them only, never change a control, and check each image for private information before committing.
