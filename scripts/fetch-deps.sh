#!/bin/sh
# Download the prebuilt transcribe.cpp xcframework (Metal embedded) into Vendor/.
# The Swift wrapper in Vendor/TranscribeCpp matches this version, so an
# xcframework from another version (a checkout updated past a bump) is
# replaced, not kept.
set -eu
VERSION="${TRANSCRIBE_CPP_VERSION:-v0.6.0}"
CHECKSUM="f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/Vendor/TranscribeCpp.xcframework"
STAMP="$DIR/.dictate-version"
ZIP="$ROOT/Vendor/TranscribeCpp.xcframework.zip"
URL="https://github.com/handy-computer/transcribe.cpp/releases/download/$VERSION/TranscribeCpp.xcframework.zip"
if [ -d "$DIR" ] && [ "$(cat "$STAMP" 2>/dev/null || true)" = "$VERSION" ]; then
  echo "xcframework $VERSION already present"; exit 0
fi
# Fetched and checked before the old one goes, so a failed download leaves
# the checkout as it was.
echo "fetching $URL"
curl -fL --progress-bar -o "$ZIP" "$URL"
actual="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
if [ "$actual" != "$CHECKSUM" ]; then
  rm -f "$ZIP"; echo "checksum mismatch: $actual" >&2; exit 1
fi
NEW="$ROOT/Vendor/.xcframework-new"
rm -rf "$NEW" && mkdir -p "$NEW"
unzip -qo "$ZIP" -d "$NEW" && rm -f "$ZIP"
[ -d "$DIR" ] && echo "replacing xcframework $(cat "$STAMP" 2>/dev/null || echo "(older version)") with $VERSION"
rm -rf "$DIR"
mv "$NEW/TranscribeCpp.xcframework" "$DIR"
rm -rf "$NEW"
printf '%s\n' "$VERSION" >"$STAMP"
# SwiftPM keeps a copy of the old framework and modules built from its
# headers; only a clean build picks up the new one. .build/bench (the
# benchmark's audio and baselines) is kept.
[ -d "$ROOT/.build" ] && find "$ROOT/.build" -mindepth 1 -maxdepth 1 ! -name bench -exec rm -rf {} +
echo "ok"
