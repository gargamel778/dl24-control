#!/bin/sh
# Builds "DL24 Control.app" from this package and signs it.
#
#   ./build-app.sh             build DL24 Control.app next to this script
#   ./build-app.sh --install   that, then copy it to /Applications (replacing an older one)
#
# Signing: with the first valid "Apple Development" identity in the keychain, or DL24_SIGN_IDENTITY
# (a name or SHA-1 hash); ad hoc ("-") when there is none. An Apple Development signature keeps the
# same designated requirement (team and bundle id) from build to build, so the keychain's "Always
# Allow" for the Wi-Fi password survives rebuilds; an ad hoc one changes with every build.
#
# For release.sh: DL24_BINARY (use this built binary, skip `swift build`), DL24_OUT (folder for the
# .app, default here), DL24_VERSION (CFBundleShortVersionString, default 0.1.0),
# DL24_SIGN_IDENTITY=- (ad hoc, no developer identity in the bundle).
#
# Demo and captures (no device reached):
#   DL24_DEMO=1 "DL24 Control.app/Contents/MacOS/DL24Control"
#   DL24_DEMO=1 DL24_PAGE=test DL24_CAPTURE=captures/test.png "DL24 Control.app/Contents/MacOS/DL24Control"
set -eu
cd "$(dirname "$0")"
binary="${DL24_BINARY:-}"
if [ -z "$binary" ]; then
    swift build -c release
    binary=.build/release/DL24Control
fi
# The icon: AppIcon.svg (design F1, icons/f-bolt-fan-green.svg) rendered to AppIcon.icns with
# rsvg-convert (librsvg) and iconutil. Without rsvg-convert an existing AppIcon.icns is kept.
if command -v rsvg-convert >/dev/null 2>&1 && [ -f AppIcon.svg ]; then
    set_dir=.build/AppIcon.iconset
    rm -rf "$set_dir"
    mkdir -p "$set_dir"
    for size in 16 32 128 256 512; do
        rsvg-convert -w "$size" -h "$size" AppIcon.svg -o "$set_dir/icon_${size}x${size}.png"
        rsvg-convert -w $((size * 2)) -h $((size * 2)) AppIcon.svg -o "$set_dir/icon_${size}x${size}@2x.png"
    done
    iconutil -c icns "$set_dir" -o AppIcon.icns
fi
out="${DL24_OUT:-.}"
mkdir -p "$out"
app="$out/DL24 Control.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/DL24Control"
if [ -f AppIcon.icns ]; then cp AppIcon.icns "$app/Contents/Resources/"; fi
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>DL24 Control</string>
  <key>CFBundleDisplayName</key><string>DL24 Control</string>
  <key>CFBundleIdentifier</key><string>local.dl24control</string>
  <key>CFBundleExecutable</key><string>DL24Control</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${DL24_VERSION:-0.1.0}</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>DL24 Control talks to the load's ESPHome module on your network when the Wi-Fi link is chosen.</string>
  <key>NSBonjourServices</key><array><string>_http._tcp</string></array>
</dict>
</plist>
EOF
identity="${DL24_SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
    identity=$(security find-identity -p codesigning -v 2>/dev/null | awk '/"Apple Development: / {print $2; exit}')
fi
if [ -n "$identity" ] && [ "$identity" != "-" ]; then
    codesign --force --timestamp=none --sign "$identity" "$app" >/dev/null
    echo "signed with $(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=\(Apple Development\).*/\1/p' | head -n 1) ($identity)"
else
    codesign --force --sign - "$app" >/dev/null
    echo "signed ad hoc (no developer identity in the bundle)"
fi
echo "built $app"
if [ "${1:-}" = "--install" ]; then
    rm -rf "/Applications/DL24 Control.app"
    cp -R "$app" /Applications/
    echo "installed /Applications/DL24 Control.app"
fi
