#!/bin/bash
# layout.sh ENTRY DEST: the module's source tree as Bazel lays it out from the registry entry ENTRY
# (modules/<name>/<version>), in DEST, a new folder: source.json's archive, downloaded and checked
# against its integrity, then its strip_prefix folder, then the entry's overlay files laid in, then
# its patches applied in source.json's order with patch_strip and no fuzz, each checked against its
# integrity first, then the entry's MODULE.bazel, as Bazel serves it. A bcr_test_module
# task runs in a folder of this tree, and reads the module through local_path_override.
set -euo pipefail
[ $# = 2 ] || { echo "usage: layout.sh ENTRY DEST"; exit 2; }
E=$1; D=$2
[ ! -e "$D" ] || { echo "::error::layout.sh: $D exists already"; exit 2; }
J="$E/source.json"
field() { python3 -I -c 'import json, sys; v = json.load(open(sys.argv[1])).get(sys.argv[2], ""); print(v)' "$J" "$1" | tr -d '\r'; }
sri_hex() { python3 -I -c 'import base64, sys; a, _, b = sys.argv[1].partition("-"); assert a == "sha256", a; print(base64.b64decode(b).hex())' "$1"; }
# macOS has shasum, and may lack sha256sum.
sha() { local s; if command -v sha256sum > /dev/null; then s="$(sha256sum "$1")"; else s="$(shasum -a 256 "$1")"; fi; s="$(echo "$s" | cut -d' ' -f1 | tr -d '\r')"; echo "${s#\\}"; }
URL="$(field url)"; SRI="$(field integrity)"; P="$(field strip_prefix)"; S="$(field patch_strip)"
[ -n "$URL" ] && [ -n "$SRI" ] || { echo "::error::layout.sh: $J has no url or integrity"; exit 2; }
A="$D.archive"
curl -fsSL --retry 3 -o "$A" "$URL"
GOT="$(sha "$A")"; WANT="$(sri_hex "$SRI")"
[ "$GOT" = "$WANT" ] || { echo "::error::layout.sh: $URL has sha256 $GOT, source.json names $WANT"; exit 1; }
echo "layout.sh: $URL, sha256 $GOT, as source.json names"
T="$D.extract"
rm -rf "$T"; mkdir -p "$T"
# --force-local: on Windows "$A" is a D:/... path, which GNU tar would read as host:file. macOS's
# bsdtar has no such flag, and needs none.
if [ "${RUNNER_OS:-}" = Windows ]; then tar --force-local -xf "$A" -C "$T"; else tar -xf "$A" -C "$T"; fi
P="${P%/}"
if [ -n "$P" ]; then
  [ -d "$T/$P" ] || { echo "::error::layout.sh: the archive has no $P folder"; exit 2; }
  mv "$T/$P" "$D"
else
  mv "$T" "$D"
fi
rm -rf "$T" "$A"
python3 -I -c 'import json, sys; [print(k, v) for k, v in json.load(open(sys.argv[1])).get("overlay", {}).items()]' "$J" | tr -d '\r' > "$D.overlay"
no=0
while read -r o h; do
  [ -n "$o" ] || continue
  [ -f "$E/overlay/$o" ] || { echo "::error::layout.sh: source.json names overlay/$o, which the entry lacks"; exit 2; }
  [ "$(sha "$E/overlay/$o")" = "$(sri_hex "$h")" ] || { echo "::error::layout.sh: overlay/$o does not match its integrity"; exit 1; }
  mkdir -p "$(dirname "$D/$o")"
  cp "$E/overlay/$o" "$D/$o"
  no=$((no + 1))
done < "$D.overlay"
rm -f "$D.overlay"
[ "$no" = "$(find "$E/overlay" -type f 2>/dev/null | wc -l | tr -d ' ')" ] || { echo "::error::layout.sh: the entry's overlay folder holds files source.json doesn't name"; exit 1; }
python3 -I -c 'import json, sys; [print(k, v) for k, v in json.load(open(sys.argv[1])).get("patches", {}).items()]' "$J" | tr -d '\r' > "$D.patches"
np=0
while read -r p h; do
  [ -n "$p" ] || continue
  f="$E/patches/$p"
  [ -f "$f" ] || { echo "::error::layout.sh: source.json names patches/$p, which the entry lacks"; exit 2; }
  [ "$(sha "$f")" = "$(sri_hex "$h")" ] || { echo "::error::layout.sh: patches/$p does not match its integrity"; exit 1; }
  patch -d "$D" -p"${S:-0}" -F 0 -i "$(cd "$(dirname "$f")" && pwd)/$p" > /dev/null \
    || { echo "::error::layout.sh: patches/$p does not apply"; exit 2; }
  np=$((np + 1))
done < "$D.patches"
rm -f "$D.patches"
# Bazel serves the registry's MODULE.bazel for the module whatever the archive holds; a test module
# reads the tree through local_path_override, so the tree gets the entry's.
if cmp -s "$E/MODULE.bazel" "$D/MODULE.bazel"; then MB="the tree's MODULE.bazel is the entry's"; else cp "$E/MODULE.bazel" "$D/MODULE.bazel"; MB="the entry's MODULE.bazel put in place of the archive's"; fi
echo "layout.sh: $D, with $no overlay files and $np patches; $MB"
