#!/bin/sh
# Draw every screen in AppTests/Screens.swift in four looks with the iOS runtime, and read the pictures on this Mac.
# No simulator is booted. scripts/run.sh builds the app and its tests first, then runs this.
#
#   scripts/readings.sh tools
#   scripts/readings.sh read APP TEST_BUNDLE SIMULATOR iphone|ipad
#
# `tools` compiles the programs in scripts/ScreenTests/ when one of them, or Xcode, has changed. `read` draws and reads. It
# exits 0 when every text can be read, 1 when one cannot, with a line for each that starts with AUDIT, and 3 when a screen
# was not drawn or not read, which is not a pass. The pictures stay in .build/readings/pictures.
set -eu
CDPATH= cd "$(dirname "$0")/.."

out="$PWD/.build/readings"
mkdir -p "$out"
sources="scripts/ScreenTests/launch.c scripts/ScreenTests/no_display.c scripts/ScreenTests/judge.swift AppUITests/AuditMeasurements.swift"

tools() {
  # What the programs are made from. A program from other sources, or from another Xcode, is made again.
  made_from="$(cat $sources scripts/readings.sh | shasum -a 256 | cut -c1-16)-$(xcrun swiftc --version 2>/dev/null | shasum -a 256 | cut -c1-8)"
  [ "$(cat "$out/made-from" 2>/dev/null)" != "$made_from" ] || [ ! -x "$out/judge" ] || return 0
  rm -f "$out/made-from"
  phone="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  mac="$(xcrun --sdk macosx --show-sdk-path)"
  machine="$(uname -m)"
  xcrun --sdk iphonesimulator clang -Wall -Werror -target "$machine-apple-ios26.0-simulator" -isysroot "$phone" \
    scripts/ScreenTests/launch.c -o "$out/launch"
  xcrun --sdk iphonesimulator clang -Wall -Werror -target "$machine-apple-ios26.0-simulator" -isysroot "$phone" -framework Foundation \
    -dynamiclib scripts/ScreenTests/no_display.c -o "$out/no_display.dylib"
  # Swift allows top-level code only in a file named main.swift when there are two files.
  mkdir -p "$out/source"
  cp scripts/ScreenTests/judge.swift "$out/source/main.swift"
  xcrun swiftc -swift-version 6 -O -target "$machine-apple-ios26.0-macabi" -sdk "$mac" \
    -F "$mac/System/iOSSupport/System/Library/Frameworks" "$out/source/main.swift" AppUITests/AuditMeasurements.swift -o "$out/judge"
  printf '%s\n' "$made_from" > "$out/made-from"
}

case "${1:-}" in
  tools) tools; exit 0 ;;
  read) ;;
  *) echo "usage: scripts/readings.sh tools | read APP TEST_BUNDLE SIMULATOR iphone|ipad" >&2; exit 2 ;;
esac

app="$2"; bundle="$3"; simulator="$4"; device="$5"
started="$(date +%s)"
tools
compiled="$(date +%s)"
echo "READINGS TOOLS took $(( compiled - started )) seconds."

# The launcher runs from a folder that holds links to all of the built app, so the app's own strings, colors, and symbols
# are the ones it finds. The built app is left as it is.
stand_in="$out/$(basename "$app")"
mkdir -p "$stand_in" "$out/pictures"
find "$stand_in" "$out/pictures" -mindepth 1 -maxdepth 1 -delete
for item in "$app"/*; do ln -s "$item" "$stand_in/"; done
cp "$out/launch" "$stand_in/launch"

platform="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer"
export SIMCTL_CHILD_DYLD_INSERT_LIBRARIES="$out/no_display.dylib"
export SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$platform/Library/Frameworks:$platform/Library/PrivateFrameworks"
export SIMCTL_CHILD_DYLD_LIBRARY_PATH="$stand_in:$platform/usr/lib"
looks=""
for look in 0 1 2 3; do
  xcrun simctl spawn --standalone "$simulator" "$stand_in/launch" "$bundle" "$out/pictures" "$device" "$look" > "$out/look-$look.log" 2>&1 &
  looks="$looks $look:$!"
done
drawn=0
for pair in $looks; do
  wait "${pair#*:}" || { drawn=3; echo "NOT DRAWN, look ${pair%%:*}:" >&2; tail -n 12 "$out/look-${pair%%:*}.log" >&2; }
done
[ "$drawn" -eq 0 ] || exit "$drawn"
echo "READINGS DRAW took $(( $(date +%s) - compiled )) seconds."
exec "$out/judge" "$out/pictures"
