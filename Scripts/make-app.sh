#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product SweepApp ${SWIFT_BUILD_FLAGS:-}

APP="Sweep.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp ".build/release/SweepApp" "$APP/Contents/MacOS/Sweep"
cp "Scripts/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Copy the SwiftPM resource bundle (rules catalog) alongside so Bundle.module can find it.
for bundle in .build/release/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Sweep</string>
  <key>CFBundleDisplayName</key><string>Sweep</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key>
  <array><string>en</string><string>ru</string></array>
  <key>CFBundleIdentifier</key><string>com.nocodia.sweep</string>
  <key>CFBundleExecutable</key><string>Sweep</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

SIGNING_KEYCHAIN="${SWEEP_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/SweepLocalSigning.keychain-db}"
SIGNING_PASSWORD_FILE="${SWEEP_SIGNING_PASSWORD_FILE:-$HOME/Library/Keychains/SweepLocalSigning.pass}"
SIGNING_IDENTITY="${SWEEP_SIGNING_IDENTITY:-Sweep Local Signing}"

if Scripts/setup-signing.sh >/dev/null 2>&1 \
    && [ -f "$SIGNING_KEYCHAIN" ] && [ -f "$SIGNING_PASSWORD_FILE" ]; then
    security unlock-keychain -p "$(cat "$SIGNING_PASSWORD_FILE")" "$SIGNING_KEYCHAIN" >/dev/null
    # A stable designated requirement (identifier + certificate root) so TCC
    # permissions survive rebuilds, unlike an ad-hoc cdhash.
    codesign --force --keychain "$SIGNING_KEYCHAIN" \
        --sign "$SIGNING_IDENTITY" --timestamp=none "$APP"
else
    echo "warning: stable signing identity unavailable, using ad-hoc signature" >&2
    echo "warning: macOS may reset folder/Full Disk Access permissions after rebuilds" >&2
    codesign --force --sign - --timestamp=none "$APP"
fi
echo "built $APP"
