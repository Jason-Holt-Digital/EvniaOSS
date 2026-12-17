#!/bin/sh
set -eu
bin="$1"
resources="$2/Contents/Resources"
configuration="${bin##*/}"
objects="$bin/../../Intermediates.noindex/EvniaKit.build/$configuration/EvniaMenu-p.build/Objects-normal/arm64"
sources="$objects/EvniaMenu.SwiftFileList"
if [ ! -s "$sources" ]; then
    echo "Missing EvniaMenu compiler outputs. Use Xcode's SwiftPM Swift Build backend." >&2
    exit 1
fi

scratch="$(mktemp -d)"
trap 'rm -f "$scratch/values.list"; rmdir "$scratch"' EXIT
printf '%s\n' "$objects"/*.swiftconstvalues > "$scratch/values.list"
mkdir -p "$resources"
version="$(xcodebuild -version)"
xcrun appintentsmetadataprocessor \
    --output "$resources" \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --module-name EvniaApp \
    --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
    --xcode-version "${version##* }" \
    --platform-family macOS --deployment-target 26.0 --target-triple arm64-apple-macos26.0 \
    --source-file-list "$sources" --swift-const-vals-list "$scratch/values.list" --force

metadata="$resources/Metadata.appintents/extract.actionsdata"
for action in GetEvniaBrightness SetEvniaBrightness; do
    if [ "$(plutil -extract "actions.$action.isDiscoverable" raw "$metadata")" != true ]; then
        echo "Missing Shortcuts metadata: $action" >&2
        exit 1
    fi
done
