#!/bin/bash
# Creates a stable local identity for signing Sweep.
#
# Why: TCC (folders, Full Disk Access) ties permissions to the code requirement.
# With an ad-hoc signature the requirement is the cdhash, which changes on every
# build, so macOS asks for access again each time. A self-signed certificate
# provides a stable designated requirement: identifier + certificate root.
#
# This is NOT a distribution certificate and not a Developer ID. The private key
# lives only in the local keychain; the password is in a 0600 file next to it.
# The script creates it once; subsequent builds reuse it.
set -euo pipefail

KEYCHAIN="${SWEEP_SIGNING_KEYCHAIN:-$HOME/Library/Keychains/SweepLocalSigning.keychain-db}"
PASSFILE="${SWEEP_SIGNING_PASSWORD_FILE:-$HOME/Library/Keychains/SweepLocalSigning.pass}"
IDENTITY="${SWEEP_SIGNING_IDENTITY:-Sweep Local Signing}"
OPENSSL="/usr/bin/openssl"

if [ -f "$KEYCHAIN" ] && [ -f "$PASSFILE" ] \
    && security find-certificate -c "$IDENTITY" "$KEYCHAIN" >/dev/null 2>&1; then
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS="$("$OPENSSL" rand -base64 24 | tr -d '\n')"
mkdir -p "$(dirname "$KEYCHAIN")"

if [ -f "$KEYCHAIN" ]; then
    security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true
    rm -f "$KEYCHAIN"
fi

cat > "$TMP/openssl.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Sweep Local Signing
O = Sweep Local
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
    -days 3650 -config "$TMP/openssl.cnf" >/dev/null 2>&1
"$OPENSSL" pkcs12 -export -descert -macalg sha1 \
    -out "$TMP/id.p12" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -passout "pass:$PASS" >/dev/null 2>&1

security create-keychain -p "$PASS" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$PASS" "$KEYCHAIN"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list \
    -S apple-tool:,apple:,codesign: -s -k "$PASS" "$KEYCHAIN" >/dev/null

umask 077
printf '%s' "$PASS" > "$PASSFILE"
chmod 600 "$PASSFILE"

echo "created signing identity '$IDENTITY' in $KEYCHAIN"
