#!/bin/bash
# Creates the "STARK LAB Local Signing" certificate that build-app.sh signs with,
# so macOS keeps your permissions for the app across rebuilds.
#
# It adds a private key to your login keychain. No program is pre-authorised to
# use it, so macOS asks when `codesign` needs it: choose Allow (not Always Allow).
# To remove it later, delete the certificate and key in Keychain Access.
set -euo pipefail

name="STARK LAB Local Signing"
if security find-identity -p codesigning | grep -qF "\"$name\""; then
    echo "\"$name\" already exists. Nothing to do."
    exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

cat > cert.cnf <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 1825 \
    -config cert.cnf -keyout key.pem -out cert.pem 2>/dev/null
passphrase="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -name "$name" \
    -out identity.p12 -passout "pass:$passphrase" 2>/dev/null

# No -T option: that would let codesign use the key without asking.
security import identity.p12 -k "$HOME/Library/Keychains/login.keychain-db" -P "$passphrase"

echo "Created \"$name\", valid for five years."
echo "macOS lists it as \"not trusted\", which is expected and doesn't stop signing."
