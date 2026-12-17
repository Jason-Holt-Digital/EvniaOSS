#!/bin/sh
set -eu
cd "$(dirname "$0")"
configuration="${1:-release}"
appName=Evnia
set --
case "$configuration" in
    release|debug) ;;
    paused) configuration=release; appName="Evnia Paused"; set -- -Xswiftc -DEVNIA_PAUSED ;;
    fixture) configuration=debug; appName="Evnia Fixture"; set -- -Xswiftc -DEVNIA_FIXTURE ;;
    *) echo "Usage: sh build-app.sh [debug|release|paused|fixture]" >&2; exit 2 ;;
esac
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build --jobs 3 -c "$configuration" --product EvniaMenu -Xswiftc -warnings-as-errors "$@"
bin="$(swift build -c "$configuration" --show-bin-path)"
app="$bin/$appName.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/EvniaMenu" "$app/Contents/MacOS/Evnia"
cp Info.plist "$app/Contents/"
cp NOTICE.md "$app/Contents/Resources/"
if [ "$appName" = Evnia ]; then
    sh package-intents.sh "$bin" "$app"
elif [ "$appName" = "Evnia Fixture" ]; then
    plutil -replace CFBundleIdentifier -string local.evnia.fixture "$app/Contents/Info.plist"
else
    plutil -replace CFBundleIdentifier -string local.evnia.paused "$app/Contents/Info.plist"
fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
