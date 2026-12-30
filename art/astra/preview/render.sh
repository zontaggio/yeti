#!/bin/sh
# From any directory, on macOS with Swift and ffmpeg.
set -eu
cd "$(dirname "$0")/../../.."
art=art/astra
out="$art/preview"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -default-isolation MainActor -target arm64-apple-macosx26.0 \
  app/Sources/YetiArt.swift "$out/main.swift" -o "$tmp/render"
"$tmp/render" "$tmp" --movies
for name in hero hero-dark mark icon-mac; do cp "$tmp/$name.svg" "$art/"; done
for name in contact silhouette icon-sizes; do cp "$tmp/$name.png" "$out/"; done
for motion in hello keep wake notFound; do
  cp "$tmp/$motion.png" "$out/"
  ffmpeg -hide_banner -loglevel error -y -framerate 60 -i "$tmp/$motion-%03d.png" \
    -pix_fmt yuv420p -vcodec libx264 -crf 15 -movflags +faststart "$out/$motion.mp4"
done
setdir="$tmp/Yeti.iconset"
mkdir "$setdir"
sips -s format png "$tmp/tile.svg" --out "$tmp/tile.png" >/dev/null
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$tmp/tile.png" --out "$setdir/icon_${size}x${size}.png" >/dev/null
  double=$((size*2))
  sips -z "$double" "$double" "$tmp/tile.png" --out "$setdir/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$setdir" -o "$art/Yeti.icns"
