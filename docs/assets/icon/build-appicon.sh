#!/bin/zsh
# Rebuilds Resources/AppIcon.icns and AppIconNight.icns from art.bmp.
# 16 and 32 pt use the coarser screen (pitch 22), 128 pt and up the finer one (pitch 19).
set -e
here=${0:A:h}
repo=${here:h:h:h}
out=$(mktemp -d)
python3 "$here/appicon.py" "$out/icon.json"
swiftc -O "$here/render.swift" -o "$out/render"
"$out/render" "$out/icon.json" "$out"
for name in AppIcon AppIconNight; do
  iconutil -c icns "$out/$name.iconset" -o "$repo/Resources/$name.icns"
done
echo "wrote $repo/Resources/AppIcon.icns and AppIconNight.icns (PNGs in $out)"
