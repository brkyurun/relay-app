#!/usr/bin/env bash
# Builds Relay.app into App/build/. Usage: scripts/build-app.sh [debug|release]
# Signs with $SIGN_IDENTITY, else an "Apple Development" identity, else a "Relay Dev"
# identity (see scripts/make-dev-cert.sh), else ad hoc.
# Every build uses the hardened runtime, which blocks code injection (DYLD_* variables,
# unsigned libraries) into an app that holds Accessibility access.
# The Relay server address is never committed (this repo is public). The build reads it
# from $RELAY_SERVER_URL, else from App/Support/server-url.local (gitignored, one line:
# https://relay.<subdomain>.workers.dev), and writes it into the built app's Info.plist.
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

SERVER_URL="${RELAY_SERVER_URL:-}"
URL_FILE="$APP_DIR/Support/server-url.local"
if [[ -z "$SERVER_URL" && -f "$URL_FILE" ]]; then
  SERVER_URL="$(tr -d '[:space:]' < "$URL_FILE")"
fi
if [[ -n "$SERVER_URL" ]]; then
  [[ "$SERVER_URL" == https://* ]] || { echo "The Relay server URL must start with https://" >&2; exit 1; }
  /usr/libexec/PlistBuddy -c "Set :RelayServerURL $SERVER_URL" "$OUT/Contents/Info.plist"
  echo "Relay server: set from $([[ -n "${RELAY_SERVER_URL:-}" ]] && echo RELAY_SERVER_URL || echo App/Support/server-url.local)"
else
  echo "warning: no Relay server URL. Put it in App/Support/server-url.local or set RELAY_SERVER_URL." >&2
fi

# Sign with a stable identity so macOS keeps Relay's Accessibility and Keychain
# approvals across rebuilds: $SIGN_IDENTITY, else a "Relay Dev" identity in the login
# keychain (scripts/make-dev-cert.sh creates one), else ad hoc, after which macOS asks
# again on every build.
# An Apple Development identity (free with any Apple ID in Xcode › Settings › Accounts)
# is best: it has a team ID, which the Keychain uses to recognise Relay across builds.
# The self-signed "Relay Dev" keeps Accessibility but not Keychain approvals, because
# without a team ID the Keychain falls back to each build's hash.
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITIES="$(security find-identity -v -p codesigning)"
  APPLE_DEV="$(sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' <<<"$IDENTITIES" | head -1)"
  if [[ -n "$APPLE_DEV" ]]; then
    IDENTITY="$APPLE_DEV"
  elif grep -q '"Relay Dev"' <<<"$IDENTITIES"; then
    IDENTITY="Relay Dev"
  fi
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
