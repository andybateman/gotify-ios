#!/bin/sh
# Draws the app icon from Gotify's logo. Needs librsvg and ImageMagick (both in Homebrew).
# iOS wants three: light, dark, and a grey one it tints to match the home screen. The gopher suits all of them.
set -e
cd "$(dirname "$0")"
out=../App/Assets.xcassets/AppIcon.appiconset
tmp=$(mktemp -d); trap 'rm -r "$tmp"' EXIT
rsvg-convert -w 960 -a gotify-logo-small.svg -o "$tmp/gopher.png"
draw() { # top colour, bottom colour, file, extra ImageMagick options
  top=$1 bottom=$2 file=$3; shift 3
  # The artwork is cropped on its left and bottom edges, so it has to sit hard in that corner.
  magick -size 1024x1024 "gradient:$top-$bottom" "$tmp/gopher.png" -gravity southwest -composite "$@" \
    -alpha off -depth 8 -strip "$out/$file"
}
mkdir -p "$out"
draw '#0B6AA6' '#00304F' light.png
draw '#0B2A3D' '#050D13' dark.png -modulate 92
draw '#2A2A2A' '#0A0A0A' tinted.png -colorspace Gray
