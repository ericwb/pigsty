#!/bin/bash
# Packages a built Pigsty.app into a compressed, drag-to-install disk image
# with the usual layout: Pigsty.app on the left, an arrow, and an Applications
# shortcut on the right, in a fixed window without toolbar or sidebar.
#   scripts/make-dmg.sh build/arm64/Pigsty.app Pigsty-1.0.0-apple-silicon.dmg
# The layout is written by dmgbuild (no Finder scripting, so it works headless in
# CI), installed on first use into build/.dmgbuild-venv from the exact, hashed
# files listed in scripts/dmg-requirements.txt.
set -euo pipefail
APP="$1"; DMG="$2"
VOLNAME="${VOLNAME:-Pigsty}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENV="$ROOT/build/.dmgbuild-venv"

if [ ! -x "$VENV/bin/dmgbuild" ] || ! "$VENV/bin/dmgbuild" --help >/dev/null 2>&1; then
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --disable-pip-version-check --require-hashes \
    -r "$ROOT/scripts/dmg-requirements.txt"
fi

rm -f "$DMG"
"$VENV/bin/dmgbuild" -s "$ROOT/scripts/dmg-settings.py" \
  -D app="$(cd "$(dirname "$APP")" && pwd)/$(basename "$APP")" -D root="$ROOT" \
  "$VOLNAME" "$DMG" >/dev/null
hdiutil verify -quiet "$DMG"

# The app people copy out must still have a valid signature.
MNT="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MNT" "$DMG"
trap 'hdiutil detach -quiet "$MNT" || true' EXIT
codesign --verify --deep --strict "$MNT/$(basename "$APP")"
echo "Built $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
