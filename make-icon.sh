#!/bin/zsh
# Redraws AppIcon.icns from IconArt in Scene.swift. Run build.sh before and after.
set -e
cd "${0:A:h}"
SET=build/AppIcon.iconset
mkdir -p $SET
build/Cablecar.app/Contents/MacOS/Cablecar --icon build/icon.png
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon.png --out $SET/icon_${size}x${size}.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon.png --out $SET/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns $SET -o AppIcon.icns
