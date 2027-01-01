#!/bin/bash
# tarball.sh: download GitHub's release tarball to $W/xz-5.8.5.tar.gz and check its SHA-256.
# Reads W, XZ_TARBALL_URL and XZ_TARBALL_SHA256.
set -euo pipefail
cd "$W"
curl -fsSL --retry 3 -o xz-5.8.5.tar.gz "$XZ_TARBALL_URL"
# Git Bash on the Windows runner has coreutils' sha256sum, macOS has shasum. Compare the digest
# itself, so that neither a missing tool nor an odd output can pass.
if command -v sha256sum >/dev/null 2>&1; then SUM="sha256sum"
elif command -v shasum >/dev/null 2>&1; then SUM="shasum -a 256"
else echo "::error::Neither sha256sum nor shasum is on PATH"; exit 1; fi
GOT="$($SUM xz-5.8.5.tar.gz | cut -d' ' -f1 | tr -d '\r')"
GOT="${GOT#\\}"
echo "sha256 by $SUM: $GOT"
[[ "$GOT" =~ ^[0-9a-f]{64}$ ]] || { echo "::error::$SUM gave no sha256 digest"; exit 1; }
[ "$GOT" = "$XZ_TARBALL_SHA256" ] || { echo "::error::xz-5.8.5.tar.gz has sha256 $GOT, not $XZ_TARBALL_SHA256"; exit 1; }
