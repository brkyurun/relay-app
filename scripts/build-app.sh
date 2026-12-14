#!/usr/bin/env bash
# Builds Relay.app into App/build/. Usage: scripts/build-app.sh [debug|release]
# Set SIGN_IDENTITY to a codesigning identity (e.g. "Apple Development: ...") to keep
# Keychain and Accessibility approvals across rebuilds. Defaults to ad-hoc signing.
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

codesign --force --sign "${SIGN_IDENTITY:--}" "$OUT"

echo "Built $OUT"
echo "Run it with: open \"$OUT\""
