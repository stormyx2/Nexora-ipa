#!/usr/bin/env bash
# remove-www.sh — strip the raw www/ folder from the built .app bundle so the
# only copy of the UI that ships is the encrypted assets.vault.
#
# Attach this as a SECOND Run Script Build Phase, after "Copy Bundle
# Resources" and after encrypt-assets.py. The order matters: encrypt-
# assets.py reads www/ as INPUT and writes assets.vault. This script
# then wipes www/ out of the bundle so there is no plaintext copy to
# unzip.
set -euo pipefail

BUNDLE="${BUILT_PRODUCTS_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"

if [ -d "${BUNDLE}/www" ]; then
    echo "[+] stripping raw www/ from .app bundle"
    rm -rf "${BUNDLE}/www"
fi

# Also strip anything else that could leak source: a build sometimes copies
# source-map files or template helpers that Xcode slipped in.
find "${BUNDLE}" -maxdepth 3 -name '*.map' -delete || true
find "${BUNDLE}" -maxdepth 3 -name 'README*' -delete || true

# Sanity: vault must exist. If not, the encrypt step failed — fail the build.
if [ ! -f "${BUNDLE}/assets.vault" ]; then
    echo "error: assets.vault missing from bundle — encrypt-assets.py did not run" >&2
    exit 1
fi
echo "[+] bundle is closed-source: $(ls -la "${BUNDLE}" | grep -c 'vault') vault file(s)"
