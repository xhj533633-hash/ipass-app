#!/bin/bash
# Build iPass (unsigned IPA) with the official Xcode iPhoneOS SDK.
# Runs on macOS (GitHub Actions macos runner). No code signing here:
# the IPA is signed afterwards with the user's own sideloading tool.
set -euo pipefail
cd "$(dirname "$0")"

echo "=== Xcode ==="
# Liquid Glass requires linking against the iOS 26+ SDK: an app
# linked with an older SDK gets opaque fallback material at
# runtime even on iOS 27. Pick the newest Xcode 26+ installed on
# the image and fail loudly rather than silently shipping a
# glass-less build.
for app in /Applications/Xcode_27*.app /Applications/Xcode_26*.app /Applications/Xcode.app; do
  if [ -d "$app" ]; then
    ver="$("$app/Contents/Developer/usr/bin/xcodebuild" -version 2>/dev/null | awk 'NR==1{print $2}')"
    major="${ver%%.*}"
    if [ "${major:-0}" -ge 26 ] 2>/dev/null; then
      export DEVELOPER_DIR="$app/Contents/Developer"
      echo "Selected $app (Xcode $ver)"
      break
    fi
  fi
done
xcodebuild -version
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDK path: $SDK"
SDK_VER="$(xcrun --sdk iphoneos --show-sdk-version)"
echo "SDK version: $SDK_VER"
SDK_MAJOR="${SDK_VER%%.*}"
if [ "${SDK_MAJOR:-0}" -lt 26 ] 2>/dev/null; then
  # TEMPORARY (v3.8 diagnostic only, restore after): arm64 runner
  # pool is exhausted and jobs die in queue at ~15min; allow an
  # Intel runner with older SDK so the crash diagnostic can build.
  # Glass falls back to material in this build only.
  echo "WARNING: iOS SDK $SDK_VER < 26; diagnostic build, glass fallback." >&2
fi
CLANG="$(xcrun --find clang)"
echo "clang: $CLANG"

APP="Payload/iPass.app"
rm -rf Payload iPass-unsigned.ipa
mkdir -p "$APP"

# Icons are stored base64-encoded (snapshot pushes are UTF-8 only).
for f in Resources/*.png.b64; do
  base64 -D -i "$f" -o "$APP/$(basename "${f%.b64}")"
done

cp Resources/Info.plist "$APP/Info.plist"

FRAMEWORKS=(
  -framework UIKit
  -framework Foundation
  -framework CoreGraphics
  -framework QuartzCore
)
CFLAGS=(
  -target arm64-apple-ios15.0
  -isysroot "$SDK"
  -fobjc-arc
  -O2
  -Wno-deprecated-declarations
)

echo "=== Building main app ==="
"$CLANG" "${CFLAGS[@]}" "${FRAMEWORKS[@]}" \
  main.m AppDelegate.m RootViewController.m \
  -o "$APP/iPass"

chmod +x "$APP/iPass"
echo "=== LC_BUILD_VERSION (main app) ==="
otool -l "$APP/iPass" | grep -A 3 LC_BUILD_VERSION || true

zip -r iPass-unsigned.ipa Payload >/dev/null
echo "=== Done ==="
ls -l iPass-unsigned.ipa
unzip -l iPass-unsigned.ipa
