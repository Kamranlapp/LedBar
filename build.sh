#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bundle="$PWD/build/LedBar.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
icon_work=$(mktemp -d)
trap 'rm -rf "$icon_work"' EXIT
iconset="$icon_work/LedBar.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/LedBar.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/LedBar.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
if ! iconutil -c icns "$iconset" -o "$bundle/Contents/Resources/LedBar.icns"; then
    if [[ ! -s "$bundle/Contents/Resources/LedBar.icns" ]]; then
        printf '%s\n' "Could not generate the app icon and no existing icon is available." >&2
        exit 1
    fi
    printf '%s\n' "Using the existing app icon."
fi
cp Info.plist "$bundle/Contents/Info.plist"
architecture="$(uname -m)"
swiftc -O -module-cache-path "${TMPDIR:-/tmp}/ledbar-swift-module-cache" -target "$architecture-apple-macos14.0" Sources/*.swift Shared/*.swift -o "$bundle/Contents/MacOS/LedBar"
xcodebuild -quiet -project Widget/LedBarWidget.xcodeproj -scheme LedBarWidget -configuration Release -derivedDataPath "$PWD/build/widget-build" build CODE_SIGNING_ALLOWED=NO
mkdir -p "$bundle/Contents/PlugIns"
ditto "$PWD/build/widget-build/Build/Products/Release/LedBarWidget.appex" "$bundle/Contents/PlugIns/LedBarWidget.appex"
identity="${CODESIGN_IDENTITY:-Developer ID Application: Kamran Akh (YLAH9S8V4W)}"
if [[ "$identity" == "-" ]]; then
    printf '%s\n' "Widget requires a code-signing identity from team YLAH9S8V4W." >&2
    exit 1
fi
codesign --force --sign "$identity" --entitlements Widget/Widget.entitlements "$bundle/Contents/PlugIns/LedBarWidget.appex"
codesign --force --options runtime --timestamp --sign "$identity" --entitlements Widget/App.entitlements "$bundle"
team="$(codesign -dv --verbose=4 "$bundle" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [[ "$team" != "YLAH9S8V4W" ]]; then
    printf '%s\n' "The widget app group requires a signing identity from team YLAH9S8V4W." >&2
    exit 1
fi
printf '%s\n' "$bundle"
