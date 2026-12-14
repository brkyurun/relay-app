#!/usr/bin/env bash
# Creates a self-signed "Relay Dev" code-signing identity in your login keychain, so
# every build of Relay is signed the same way and macOS keeps its Accessibility and
# Keychain approvals across rebuilds. scripts/build-app.sh uses it automatically.
#
# Run it yourself, once:  scripts/make-dev-cert.sh
# The last step asks for your Mac password: macOS has to trust the certificate for
# code signing. The private key never leaves your login keychain; the temporary
# files are deleted when the script ends. Undo: open Keychain Access, find
# "Relay Dev" under login > My Certificates and delete it.
set -euo pipefail

NAME="Relay Dev"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
OPENSSL=/usr/bin/openssl

if security find-identity -v -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\""; then
  echo "A valid \"$NAME\" identity already exists. Nothing to do."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null

# A one-time password only protects the temporary .p12 file on its way into the keychain.
P12_PASS="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/relay-dev.p12" -passout "pass:$P12_PASS"

# -T lets codesign use the key without asking each time. -x makes the private key
# non-exportable, so nothing can copy it out of the keychain to sign code elsewhere.
security import "$TMP/relay-dev.p12" -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign -x >/dev/null
echo "Imported \"$NAME\" into $(basename "$KEYCHAIN")."

echo "Now trusting it for code signing. macOS will ask for your password."
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\""; then
  echo "Done. Rebuild with scripts/build-app.sh; it will sign with \"$NAME\"."
else
  echo "The identity was imported but isn't valid for code signing yet." >&2
  exit 1
fi
