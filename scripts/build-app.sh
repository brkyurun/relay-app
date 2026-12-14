#!/usr/bin/env bash
# Builds Relay.app into App/build/. Usage: scripts/build-app.sh [debug|release]
# Signs with $SIGN_IDENTITY, else a "Relay Dev" identity if one exists (see
# scripts/make-dev-cert.sh), else ad hoc.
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

# Sign with a stable identity so macOS keeps Relay's Accessibility and Keychain
# approvals across rebuilds: $SIGN_IDENTITY, else a "Relay Dev" identity in the login
# keychain (scripts/make-dev-cert.sh creates one), else ad hoc, after which macOS asks
# again on every build.
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -v -p codesigning | grep -q '"Relay Dev"'; then
  IDENTITY="Relay Dev"
fi
SIGN_ARGS=(--force --options runtime --sign "${IDENTITY:--}")
# Secure timestamps come from Apple and only work with Apple-issued identities.
case "$IDENTITY" in
  "Developer ID"*|"Apple Development"*|"Apple Distribution"*) SIGN_ARGS+=(--timestamp) ;;
esac
codesign "${SIGN_ARGS[@]}" "$OUT"
codesign --verify --strict "$OUT"
echo "Signed with: ${IDENTITY:-ad hoc}"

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
