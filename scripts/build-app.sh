#!/bin/bash
# Builds and signs Pigsty.app.
#
#   scripts/build-app.sh                  # this Mac's architecture → build/Pigsty.app
#   ARCH=x86_64 scripts/build-app.sh      # Intel build → build/x86_64/Pigsty.app
#   (cross-architecture builds, and all builds on CI, go to build/<arch>/)
#
# Environment:
#   ARCH           arm64 | x86_64 (default: this Mac's)
#   VERSION        sets CFBundleShortVersionString, e.g. 1.0.0 (default: Info.plist's)
#   BUILD_NUMBER   sets CFBundleVersion
#   SIGN_IDENTITY  codesigning identity, "-" for ad hoc (default: your first certificate, if any)
set -euo pipefail
cd "$(dirname "$0")/.."

native="$(uname -m)"
arch="${ARCH:-$native}"
case "$arch" in arm64|x86_64) ;; *) echo "ARCH must be arm64 or x86_64" >&2; exit 1 ;; esac
out=build
if [ "$arch" != "$native" ] || [ -n "${CI:-}" ]; then out="build/$arch"; fi
swift build -c release --arch "$arch" --product Pigsty
bin="$(swift build -c release --arch "$arch" --show-bin-path)/Pigsty"
app="$out/Pigsty.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# SwiftPM records the minimum macOS version as the SDK version, which would give
# the app the old window style. Put the real one back.
minos="$(plutil -extract LSMinimumSystemVersion raw Support/Info.plist)"
vtool -set-build-version macos "$minos" "$(xcrun --show-sdk-version)" -replace \
    -output "$app/Contents/MacOS/Pigsty" "$bin"
chmod +x "$app/Contents/MacOS/Pigsty"
cp Support/Info.plist "$app/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"; fi
if [ -n "${BUILD_NUMBER:-}" ]; then plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$app/Contents/Info.plist"; fi

if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
    swift scripts/make-icon.swift build/AppIcon.iconset
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$app/Contents/Resources/"

# Not sandboxed: a sandboxed app can't read other processes or scan the disk.
# With a real certificate, Full Disk Access survives rebuilds.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')}"
codesign --force --options runtime --entitlements Support/Pigsty.entitlements --sign "${identity:--}" "$app"
codesign --verify --deep --strict "$app"
echo "Built $PWD/$app ($arch)"
