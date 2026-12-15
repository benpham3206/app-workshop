#!/bin/sh
# Check the app's Swift against .swift-format, or rewrite it to match.
#
#   scripts/format.sh lint     name each line that is not in that format, and change nothing
#   scripts/format.sh format   rewrite the files in that format
#
# `make check` runs lint after the structure check. .swift-format is yours to change: it starts
# as the starter's own style, four spaces and lines up to 160 characters. swift-format comes
# with Xcode. Without it, lint says it was not run, because a check that did not run is not a pass.
#
# It reads the Swift in App, Shared, Watch, Widgets, AppTests, and AppUITests. Add a folder of your own to
# the list below.
set -eu
CDPATH= cd "$(dirname "$0")/.."

action="${1:-lint}"
case "$action" in
  lint | format) ;;
  *)
    echo "usage: scripts/format.sh [lint|format]" >&2
    exit 64
    ;;
esac

tool="$(xcrun --find swift-format 2>/dev/null || command -v swift-format 2>/dev/null || true)"
if [ -z "$tool" ]; then
  echo "Format: not run (swift-format is not installed; it comes with Xcode)"
  [ "$action" = lint ] && exit 0
  exit 1
fi

set --
for folder in App Shared Watch Widgets AppTests AppUITests; do
  [ -d "$folder" ] && set -- "$@" "$folder"
done
if [ "$#" -eq 0 ]; then
  echo "Format: not run (this app has no Swift folders)"
  exit 0
fi

case "$action" in
  lint)
    if "$tool" lint --strict --parallel --recursive --configuration .swift-format "$@"; then
      echo "Format: checked"
    else
      echo "Format: FAIL. Run \`make format\`, then read the diff."
      exit 1
    fi
    ;;
  format)
    "$tool" format --in-place --parallel --recursive --configuration .swift-format "$@"
    echo "Format: rewritten to match .swift-format"
    ;;
esac
