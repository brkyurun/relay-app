#!/usr/bin/env bash
# Builds Relay.app into App/build/. Usage: scripts/build-app.sh [debug|release]
# Set SIGN_IDENTITY to a codesigning identity (e.g. "Apple Development: ...") to keep
# Keychain and Accessibility approvals across rebuilds. Defaults to ad-hoc signing.
# Every build uses the hardened runtime, which blocks code injection (DYLD_* variables,
# unsigned libraries) into an app that holds Accessibility access.
# To distribute, set SIGN_IDENTITY to a "Developer ID Application: ..." identity and
# NOTARY_PROFILE to a profile saved with `xcrun notarytool store-credentials`.
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/App"
OUT="$APP_DIR/build/Relay.app"

cd "$APP_DIR"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/RelayApp"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/RelayApp"
cp "$APP_DIR/Support/Info.plist" "$OUT/Contents/Info.plist"
cp "$APP_DIR/Support/AppIcon.icns" "$OUT/Contents/Resources/AppIcon.icns"

SIGN_ARGS=(--force --options runtime --sign "${SIGN_IDENTITY:--}")
# Secure timestamps need a real identity; ad-hoc signatures can't carry one.
[[ -n "${SIGN_IDENTITY:-}" ]] && SIGN_ARGS+=(--timestamp)
codesign "${SIGN_ARGS[@]}" "$OUT"
codesign --verify --strict "$OUT"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  [[ -n "${SIGN_IDENTITY:-}" ]] || { echo "NOTARY_PROFILE needs a Developer ID SIGN_IDENTITY" >&2; exit 1; }
  ZIP="$APP_DIR/build/Relay.zip"
  ditto -c -k --keepParent "$OUT" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$OUT"
  rm -f "$ZIP"
fi

echo "Built $OUT"
echo "Run it with: open \"$OUT\""
