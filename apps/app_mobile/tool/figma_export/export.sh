#!/bin/bash
# Exports every screen of the app for the Figma board; see README.md.
#   ./export.sh            capture, then print what to do next
#   ./export.sh --serve    capture, then serve the export for the Figma page
# FIGMA_EXPORT_OUT sets the output folder (default: build/figma_export at
# the repo root). macOS only: the icon outlines are read with CoreText.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app="$(cd "$here/../.." && pwd)"
repo="$(cd "$app/../.." && pwd)"
out="${FIGMA_EXPORT_OUT:-$repo/build/figma_export}"
port="${FIGMA_EXPORT_PORT:-8765}"
mkdir -p "$out"

echo "Capturing the screens (about five minutes)..."
(cd "$app" && FIGMA_EXPORT_OUT="$out" flutter test --no-pub tool/figma_export/capture.dart)

echo "Reading the icon outlines..."
swift "$here/glyphs.swift" "$out/MaterialIcons-Regular.otf" \
  "$out/icon_codepoints.json" > "$out/icon_glyphs.json"

rm -rf "$out/js"
cp -R "$here/figma" "$out/js"

screens="$(find "$out/screens" -name '*.png' | wc -l | tr -d ' ')"
echo "Exported $screens screens to $out"
if grep -qE '^(WARNING|ERROR)' "$out/capture.log"; then
  echo "Check these before building the board:"
  grep -E '^(WARNING|ERROR)' "$out/capture.log" | sed 's/^/  /'
fi

if [ "${1:-}" = "--serve" ]; then
  exec python3 "$here/serve.py" "$out" "$port"
fi
echo "Next: python3 $here/serve.py $out $port, then the console lines in README.md"
