#!/bin/sh
# Build, sign, notarize and package the app, then optionally open a draft GitHub release.
#
#   sh scripts/release.sh                 build and notarize into dist/
#   sh scripts/release.sh --release OWNER/NAME   also create a draft release
#
# Notarization credentials, one of:
#   NOTARY_PROFILE=name      a profile saved with `xcrun notarytool store-credentials`
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_PRIVATE_KEY_PATH   an App Store Connect API key
#
# The Sparkle appcast is signed with the EdDSA key in the keychain (account evniaoss),
# or with the key file in SPARKLE_KEY_FILE.
set -eu
cd "$(dirname "$0")/.."

identity="${SIGN_IDENTITY:-Developer ID Application: Jason Holt Digital, LLC (Y5X2KD296P)}"
sparkle=.build/artifacts/sparkle/Sparkle
repo=""
case "${1:-}" in
    "") ;;
    --release) repo="${2:?Usage: sh scripts/release.sh [--release OWNER/NAME]}" ;;
    *) echo "Usage: sh scripts/release.sh [--release OWNER/NAME]" >&2; exit 2 ;;
esac

if [ -n "$(git status --porcelain)" ]; then
    echo "Commit or stash changes first; releases are built from a clean tree." >&2
    exit 1
fi

notarize() {
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
    else
        : "${ASC_KEY_ID:?Set NOTARY_PROFILE or ASC_KEY_ID, ASC_ISSUER_ID and ASC_PRIVATE_KEY_PATH}"
        xcrun notarytool submit "$1" --key "$ASC_PRIVATE_KEY_PATH" \
            --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait
    fi | tee "$dist/notary.log"
    # notarytool exits 0 even when Apple rejects the upload.
    grep -q 'status: Accepted' "$dist/notary.log"
}

name="$(plutil -extract CFBundleName raw Info.plist)"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
tag="v$version"
dist="dist/$version"
rm -rf "$dist"
mkdir -p "$dist"

swift test --jobs 3
app="$(sh build-app.sh release | tail -n 1)"
ditto "$app" "$dist/$name.app"
app="$dist/$name.app"

# Sign Sparkle's helpers inside-out, then the framework, the Diagnostic, then the app (never --deep).
framework="$app/Contents/Frameworks/Sparkle.framework"
for code in "$framework/Versions/B/XPCServices/Installer.xpc" "$framework/Versions/B/XPCServices/Downloader.xpc" \
    "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework" \
    "$app/Contents/Helpers/evnia" "$app"; do
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$identity" "$code"
done
codesign --verify --strict --deep "$app"

ditto -c -k --keepParent "$app" "$dist/notarize.zip"
notarize "$dist/notarize.zip"
rm "$dist/notarize.zip"
xcrun stapler staple "$app"

stage="$dist/dmg"
mkdir "$stage"
ditto "$app" "$stage/$name.app"
ln -s /Applications "$stage/Applications"
dmg="$dist/$name-$version.dmg"
hdiutil create -quiet -volname "$name $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"
rm -rf "$stage"
codesign --force --timestamp --sign "$identity" "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"

spctl -a -vv -t exec "$app"
spctl -a -vv -t open --context context:primary-signature "$dmg"
xcrun stapler validate "$dmg"

(cd "$dist" && shasum -a 256 "$name-$version.dmg" > SHA256SUMS.txt && cat SHA256SUMS.txt)

notes="$dist/notes.md"
{
    printf '%s %s, an unofficial menu bar app for Philips Evnia monitors. Apple silicon, macOS 26 or newer.\n\n' "$name" "$version"
    if [ -f "docs/release-notes/$version.md" ]; then cat "docs/release-notes/$version.md"; printf '\n'; fi
    printf 'Signed with Developer ID and notarized by Apple.\n\n'
    printf 'SHA-256: `%s`\n' "$(cut -d ' ' -f 1 "$dist/SHA256SUMS.txt")"
} > "$notes"

# The feed is served from the latest published release, so it only changes when a draft is published.
feed_repo="${repo:-Jason-Holt-Digital/EvniaOSS}"
feed="$dist/appcast"
mkdir "$feed"
cp "$dmg" "$feed/"
cp "$notes" "$feed/$name-$version.md"
if [ -n "${SPARKLE_KEY_FILE:-}" ]; then
    set -- --ed-key-file "$SPARKLE_KEY_FILE"
else
    set -- --account evniaoss
fi
"$sparkle/bin/generate_appcast" "$@" --embed-release-notes \
    --download-url-prefix "https://github.com/$feed_repo/releases/download/$tag/" \
    --link "https://github.com/$feed_repo" "$feed"
grep -q 'sparkle:edSignature=' "$feed/appcast.xml"
cp "$feed/appcast.xml" "$dist/appcast.xml"

if [ -n "$repo" ]; then
    set -- "$dmg" "$dist/SHA256SUMS.txt" "$dist/appcast.xml"
    if gh release view "$tag" --repo "$repo" --json isDraft --jq .isDraft 2>/dev/null | grep -qx true; then
        gh release upload "$tag" "$@" --repo "$repo" --clobber
    else
        gh release create "$tag" "$@" --repo "$repo" \
            --draft --verify-tag --title "$name $version" --notes-file "$notes"
    fi
fi
printf '%s\n' "$dmg"
