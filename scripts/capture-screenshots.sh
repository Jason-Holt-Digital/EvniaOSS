#!/bin/sh
# Capture README screenshots.
#
#   sh scripts/capture-screenshots.sh [output-dir]          simulated debug build
#   sh scripts/capture-screenshots.sh --live [output-dir]   menu panel of the running app
#
# Simulated captures show fixture values and a "Simulated display" badge, and never
# talk to a monitor. Live capture reopens the running app, which reads (never
# writes) the monitor, then closes the panel with Escape through cua-driver.
set -eu
cd "$(dirname "$0")/.."
live=false
if [ "${1:-}" = --live ]; then
    live=true
    shift
fi
out="${1:-docs/screenshots}"
exe="$(plutil -extract CFBundleExecutable raw Info.plist)"
mkdir -p "$out"

shoot() {
    sleep "$2"
    id="$(swift scripts/front-window.swift "$1")"
    screencapture -x -o -l "$id" "$3"
}

if $live; then
    pid="$(pgrep -x "$exe" | head -n 1)"
    bundle="$(dirname "$(dirname "$(dirname "$(ps -o comm= -p "$pid")")")")"
    open "$bundle"
    shoot "$pid" 3 "$out/menu.png"
    cua-driver call press_key "{\"pid\": $pid, \"key\": \"escape\"}" > /dev/null
    ls -l "$out/menu.png"
    exit
fi

app="$(sh build-app.sh debug | tail -n 1)"
capture() {
    name="$1"
    shift
    "$app/Contents/MacOS/$exe" --simulated "$@" &
    pid=$!
    shoot "$pid" 4 "$out/$name.png"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
}
capture menu --light
capture menu-dark --dark
capture brightness-keys --light --settings
capture all-controls --light --details
ls -l "$out"
