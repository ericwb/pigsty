#!/bin/bash
# Checks a built Pigsty.app: architecture, SDK and signature.
#   scripts/verify-app.sh build/arm64/Pigsty.app arm64
set -euo pipefail
APP="$1"; ARCH="$2"
BIN="$APP/Contents/MacOS/Pigsty"
fail() { echo "$1" >&2; exit 1; }

archs="$(lipo -archs "$BIN")"
[ "$archs" = "$ARCH" ] || fail "expected $ARCH binary, got $archs"
# An SDK older than 26 here would give the app the old window style.
sdk="$(vtool -show-build "$BIN" | awk '$1 == "sdk" {print $2; exit}')"
[ "${sdk%%.*}" -ge 26 ] || fail "built with SDK $sdk, expected 26 or later"
codesign --verify --deep --strict --verbose=1 "$APP"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
echo "OK: $APP is a signed $ARCH build ($(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"))"
