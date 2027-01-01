#!/bin/bash
# bazelisk_linux.sh: put this release of Bazelisk, checked by SHA-256, in $W/bin and ahead of any other
# on the later steps' PATH. Reads W, BAZELISK_VERSION and BAZELISK_SHA256_LINUX_{ARM64,AMD64}.
set -euo pipefail
case "$(uname -m)" in
  aarch64) A=linux-arm64; SUM="$BAZELISK_SHA256_LINUX_ARM64" ;;
  x86_64) A=linux-amd64; SUM="$BAZELISK_SHA256_LINUX_AMD64" ;;
  *) echo "::error::unknown machine $(uname -m)"; exit 1 ;;
esac
mkdir -p "$W/bin"
curl -fsSL --retry 3 -o "$W/bin/bazelisk" \
  "https://github.com/bazelbuild/bazelisk/releases/download/$BAZELISK_VERSION/bazelisk-$A"
GOT="$(sha256sum "$W/bin/bazelisk" | cut -d' ' -f1)"
[ "$GOT" = "$SUM" ] || { echo "::error::bazelisk-$A has SHA-256 $GOT, expected $SUM"; exit 1; }
chmod +x "$W/bin/bazelisk"
echo "$W/bin" >> "$GITHUB_PATH"
