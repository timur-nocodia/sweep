#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${SWEEP_APP:-$ROOT/Sweep.app}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo 0.1.0)"
OUT_DIR="$ROOT/dist"
DMG="$OUT_DIR/Sweep-$VERSION.dmg"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sweep-dmg.XXXXXX")"
STAGE="$TMP/stage"
MOUNT="/Volumes/Sweep"
RW_DMG="$TMP/Sweep-rw.dmg"
MOUNTED=0

cleanup() {
    if [ "$MOUNTED" = "1" ]; then
        hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if [ ! -d "$APP" ]; then
    echo "error: $APP not found; run ./Scripts/make-app.sh first" >&2
    exit 1
fi

mkdir -p "$OUT_DIR" "$STAGE"
# Use an ad-hoc signature for sharing: a local self-signed certificate
# is not known to other Macs and often reports "damaged". Ad-hoc at least
# lets users open it via right-click → Open. The local Sweep.app is left untouched.
SHARE_APP="$TMP/Sweep.app"
ditto "$APP" "$SHARE_APP"
codesign --force --sign - --timestamp=none "$SHARE_APP" >/dev/null
codesign --verify --deep --strict "$SHARE_APP"
ditto "$SHARE_APP" "$STAGE/Sweep.app"
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/Scripts/DMG-README.txt" "$STAGE/README.txt"
chflags hidden "$STAGE/README.txt"
mkdir -p "$STAGE/.background"
cp "$ROOT/Scripts/DMGBackground.png" "$STAGE/.background/background.png"
chflags hidden "$STAGE/.background"

hdiutil create -volname "Sweep" -srcfolder "$STAGE" -ov \
    -format UDRW -fs HFS+ "$RW_DMG" >/dev/null
if [ -d "$MOUNT" ]; then
    hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
fi
hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen \
    -mountpoint "$MOUNT" >/dev/null
MOUNTED=1
cp "$ROOT/Scripts/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
chflags hidden "$MOUNT/.VolumeIcon.icns"
SetFile -a C "$MOUNT" >/dev/null 2>&1 || true
# Finder must see the volume first; otherwise tell disk "Sweep" returns -1728.
open "$MOUNT" >/dev/null 2>&1 || true
sleep 1

# Finder layout. If Automation is unavailable, the DMG is still usable.
/usr/bin/osascript <<'APPLESCRIPT' || \
    echo "warning: Finder layout may not have been applied (Automation permission)" >&2
tell application "Finder"
    tell disk "Sweep"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 180, 860, 640}
        set theViewOptions to icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 80
        set text size of theViewOptions to 13
        set background picture of theViewOptions to file ".background:background.png"
        set position of item "Sweep.app" of container window to {170, 210}
        set position of item "Applications" of container window to {490, 210}
        close
        open
        update without registering applications
        delay 1
    end tell
end tell
APPLESCRIPT

# Finder bookkeeping directories must not end up in the public image.
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes" 2>/dev/null || true
hdiutil detach "$MOUNT" >/dev/null
MOUNTED=0

rm -f "$DMG"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null

# The DMG is also ad-hoc: a local certificate will not be trusted on another Mac.
codesign --force --sign - --timestamp=none "$DMG" >/dev/null 2>&1 || true

hdiutil verify "$DMG" >/dev/null
(cd "$OUT_DIR" && shasum -a 256 "$(basename "$DMG")" > SHA256SUMS.txt)
echo "built $DMG"
cat "$OUT_DIR/SHA256SUMS.txt"
