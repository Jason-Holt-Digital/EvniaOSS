#!/bin/sh
set -eu
cd "$(dirname "$0")"
configuration="${1:-release}"
name="$(plutil -extract CFBundleName raw Info.plist)"
appName="$name"
set --
case "$configuration" in
    release|debug) ;;
    paused) configuration=release; appName="$name Paused"; set -- -Xswiftc -DEVNIA_PAUSED ;;
    fixture) configuration=debug; appName="$name Fixture"; set -- -Xswiftc -DEVNIA_FIXTURE ;;
    *) echo "Usage: sh build-app.sh [debug|release|paused|fixture]" >&2; exit 2 ;;
esac
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --jobs 3 -c "$configuration" --product EvniaMenu -Xswiftc -warnings-as-errors "$@"
swift build --jobs 3 -c "$configuration" --product evnia -Xswiftc -warnings-as-errors "$@"
bin="$(swift build -c "$configuration" --show-bin-path)"
app="$bin/$appName.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks" "$app/Contents/Helpers"
cp "$bin/EvniaMenu" "$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw Info.plist)"
cp "$bin/evnia" "$app/Contents/Helpers/evnia"
rm -rf "$app/Contents/Frameworks/Sparkle.framework"
ditto "$bin/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp Info.plist "$app/Contents/"
cp NOTICE.md "$app/Contents/Resources/"
if [ -d Icon/AppIcon.icon ]; then
    partial="$(mktemp)"
    xcrun actool "$PWD/Icon/AppIcon.icon" --compile "$app/Contents/Resources" --platform macosx \
        --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist "$partial" > /dev/null
    rm -f "$partial"
    plutil -replace CFBundleIconName -string AppIcon "$app/Contents/Info.plist"
    plutil -replace CFBundleIconFile -string AppIcon "$app/Contents/Info.plist"
elif [ -f Icon/AppIcon.icns ]; then
    cp Icon/AppIcon.icns "$app/Contents/Resources/"
    plutil -replace CFBundleIconFile -string AppIcon "$app/Contents/Info.plist"
fi
if [ "$appName" = "$name" ]; then
    sh package-intents.sh "$bin" "$app"
elif [ "$appName" = "$name Fixture" ]; then
    plutil -replace CFBundleIdentifier -string local.evnia.fixture "$app/Contents/Info.plist"
else
    plutil -replace CFBundleIdentifier -string local.evnia.paused "$app/Contents/Info.plist"
fi
codesign --force --sign - --timestamp=none "$app/Contents/Helpers/evnia"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
