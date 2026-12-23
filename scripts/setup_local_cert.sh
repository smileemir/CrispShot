#!/bin/zsh
set -euo pipefail

CERT_NAME="CrispShot Local Sign"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "\"${CERT_NAME}\""; then
    echo "✅ Certificate '${CERT_NAME}' already exists in your login keychain."
    exit 0
fi

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

cat > "$TMPDIR/ext.cnf" << 'EOF'
[req]
distinguished_name = dn
x509_extensions = codesign_ext
prompt = no

[dn]
CN = CrispShot Local Sign

[codesign_ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "🔐 Generating 10-year local Code Signing certificate '${CERT_NAME}'..."
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMPDIR/key.pem" \
    -out "$TMPDIR/cert.pem" \
    -days 3650 \
    -config "$TMPDIR/ext.cnf" 2>/dev/null

openssl pkcs12 -export \
    -inkey "$TMPDIR/key.pem" \
    -in "$TMPDIR/cert.pem" \
    -out "$TMPDIR/cert.p12" \
    -name "${CERT_NAME}" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -passout pass:crispshot-local-import

security import "$TMPDIR/cert.p12" \
    -k "$KEYCHAIN" \
    -P "crispshot-local-import" \
    -T /usr/bin/codesign

echo "✅ Imported '${CERT_NAME}' into ${KEYCHAIN}."
echo "👉 Run ./scripts/build_app.sh — macOS Screen Recording permissions will now persist across every future rebuild!"
