#!/bin/sh
# Render the app icon in every appearance the system draws it in, before it ships.
#
#   scripts/icon-preview.sh
#
# Writes PNGs and an index.html that shows them on light and dark backgrounds to
# docs/quality/evidence/icon/. Uses ictool, which ships inside Icon Composer in Xcode 26 or later.
set -eu
CDPATH= cd "$(dirname "$0")/.."

icon="Shared/AppIcon.icon"
devices="{{RUN_DEVICES}}"
out="docs/quality/evidence/icon"
tool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ ! -x "$tool" ]; then
  echo "Icon Composer is missing. It ships with Xcode 26 or later; open the icon there with: open $icon" >&2
  exit 1
fi

mkdir -p "$out"
render() {
  "$tool" "$icon" --export-image --output-file "$out/$1.png" --platform "$2" --rendition "$3" \
    --width 512 --height 512 --scale 1 >/dev/null
  images="$images $1"
}
images=""
case " $devices " in
  *" iphone "*|*" ipad "*)
    for rendition in Default Dark ClearLight ClearDark TintedLight TintedDark; do render "ios-$rendition" iOS "$rendition"; done ;;
esac
case " $devices " in *" mac "*) render "mac-Default" macOS Default; render "mac-Dark" macOS Dark ;; esac
case " $devices " in *" watch "*) render "watch-Default" watchOS Default ;; esac

{
  echo '<!doctype html><meta charset="utf-8"><title>App icon</title>'
  echo '<style>body{margin:0;font:13px system-ui}section{display:flex;flex-wrap:wrap;gap:24px;padding:24px}'
  echo 'section.dark{background:#1c1c1e;color:#f2f2f7}figure{margin:0;text-align:center}img{width:128px;height:128px}</style>'
  for ground in light dark; do
    echo "<section class=\"$ground\">"
    for image in $images; do echo "<figure><img src=\"$image.png\" alt=\"\"><figcaption>$image</figcaption></figure>"; done
    echo '</section>'
  done
} > "$out/index.html"
echo "Rendered$images. Open $out/index.html"
