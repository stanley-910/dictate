#!/bin/sh
# Build a release binary, wrap it in dist/Hum.app, and sign it.
#
# Signing identity: set HUM_SIGN_IDENTITY to the name of a self-signed
# code-signing certificate in your login keychain (Keychain Access > Certificate
# Assistant > Create a Certificate, type "Code Signing"). A stable identity keeps
# the Accessibility and Microphone grants across rebuilds. Without one, the
# script falls back to ad-hoc signing and macOS will re-prompt after every build.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# The default is hum-dev; installs from before the rename have dictate-dev,
# which keeps working so their grants are kept.
signing_ids="$(security find-identity -v -p codesigning 2>/dev/null || true)"
IDENTITY="${HUM_SIGN_IDENTITY:-hum-dev}"
if [ -z "${HUM_SIGN_IDENTITY:-}" ] && ! printf '%s' "$signing_ids" | grep -q '"hum-dev"' \
  && printf '%s' "$signing_ids" | grep -q '"dictate-dev"'; then
  IDENTITY=dictate-dev
fi
APP="$ROOT/dist/Hum.app"

# The xcframework is not in git: fetch it, or replace one from an older version.
"$ROOT/scripts/fetch-deps.sh"
# Never package an old binary when this build fails.
if ! out="$(swift build -c release 2>&1)"; then
  printf '%s\n' "$out" | grep -E 'error' | head -20 >&2
  echo "build failed" >&2
  exit 1
fi
printf '%s\n' "$out" | tail -1
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp ".build/release/hum" "$APP/Contents/MacOS/hum"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
# The icon, and its night version for the Dock in dark mode (Settings › Appearance).
cp "Resources/AppIcon.icns" "Resources/AppIconNight.icns" "$APP/Contents/Resources/"
# The version is the release tag this is built from (git describe: "0.2.0",
# or "0.2.0-3-gabc1234" for commits after it); 0.0.0 with no tag at all.
desc="$(git -C "$ROOT" describe --tags --match 'v[0-9]*' 2>/dev/null || true)"
[ -n "$desc" ] || desc="v0.0.0-g$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
desc="${desc#v}"
short="${desc%%-*}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $short" -c "Set :CFBundleVersion $short" \
  -c "Add :HumVersion string $desc" "$APP/Contents/Info.plist"
# CTranscribe ships as a dynamic framework inside the xcframework; bundle it.
cp -R "Vendor/TranscribeCpp.xcframework/macos-arm64_x86_64/CTranscribe.framework" "$APP/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/hum" 2>/dev/null || true

if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP/Contents/Frameworks/CTranscribe.framework"
  codesign --force --sign "$IDENTITY" --identifier cc.stanleywang.hum "$APP"
  echo "signed with $IDENTITY"
else
  codesign --force --sign - "$APP/Contents/Frameworks/CTranscribe.framework"
  codesign --force --sign - --identifier cc.stanleywang.hum "$APP"
  echo "ad-hoc signed (no '$IDENTITY' certificate found; TCC grants will not survive rebuilds)"
fi
codesign --verify --verbose=1 "$APP"
echo "built $APP"
