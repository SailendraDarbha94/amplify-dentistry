#!/bin/bash
# Draws the app icon in every size Android and iOS ask for, from icon.svg.
# macOS only (AppKit draws the SVG). Run it after changing icon.svg; the
# Android adaptive icon (res/drawable/ic_launcher_foreground.xml) holds the
# same tooth as a vector and is edited by hand.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app="$(cd "$here/../.." && pwd)"
draw() { swift "$here/render.swift" "$here/icon.svg" "$1" "$2"; }

# iOS: the sizes listed in the asset catalogue.
set_dir="$app/ios/Runner/Assets.xcassets/AppIcon.appiconset"
python3 - "$set_dir/Contents.json" <<'PY' | sort -u | while read -r file pixels; do draw "$set_dir/$file" "$pixels"; done
import json, sys
for image in json.load(open(sys.argv[1]))["images"]:
    points = float(image["size"].split("x")[0])
    print(image["filename"], round(points * int(image["scale"][0])))
PY

# Android: the plain icon for launchers older than adaptive icons.
res="$app/android/app/src/main/res"
for pair in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  draw "$res/mipmap-${pair%%:*}/ic_launcher.png" "${pair##*:}"
done
echo "Icons written."
