#!/bin/bash
set -euo pipefail

OMNI_ASC="/var/lib/omni/omni.asc"

if [ -s "$OMNI_ASC" ]; then
  echo "Existing etcd encryption key found at ${OMNI_ASC}, skipping generation."
  exit 0
fi

mkdir -p "$(dirname "$OMNI_ASC")"

KEY_EMAIL="omni@internal.local"
if ! gpg --list-secret-keys "$KEY_EMAIL" >/dev/null 2>&1; then
  gpg --batch --passphrase '' --quick-generate-key \
    "Omni (Used for etcd data encryption) <${KEY_EMAIL}>" rsa4096 cert never

  FINGERPRINT=$(gpg --list-secret-keys --with-colons "$KEY_EMAIL" \
    | awk -F: '$1 == "fpr" { print $10; exit }')

  gpg --batch --passphrase '' --quick-add-key "$FINGERPRINT" rsa4096 encr never
fi

gpg --export-secret-key --armor "$KEY_EMAIL" > "$OMNI_ASC"
chmod 600 "$OMNI_ASC"
echo "Generated etcd encryption key at ${OMNI_ASC}"
