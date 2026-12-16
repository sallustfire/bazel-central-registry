#!/bin/bash
# The HDF5 probe's (ci-probe/hdf5-2.3.0-r9), with two changes: the tarball is read from stdin, and
# the entry's patches are applied after the overlay, as Bazel's http_archive applies them (HDF5 has
# none, netcdf-c has one), as the unix probe's layout.sh applies them.
# layout.sh TARBALL ENTRY DEST: the module's root as the registry serves it, in DEST, a new folder:
# the release tarball's strip_prefix folder, and ENTRY/overlay (the registry entry's overlay
# files) laid in. ENTRY/MODULE.bazel must then equal the root's MODULE.bazel. Each tree that a step
# runs Bazel in is laid out afresh, so that nothing an earlier step added is in it. The overlay's
# hashes are the source job's hash gate's to check.
set -eu
[ $# = 3 ] || { echo "usage: layout.sh TARBALL ENTRY DEST"; exit 2; }
[ ! -e "$3" ] || { echo "::error::layout.sh: $3 exists already"; exit 2; }
[ -d "$2/overlay" ] || { echo "::error::layout.sh: $2 has no overlay folder"; exit 2; }
# The tarball's entries sit under source.json's strip_prefix, which may come after a "./" (HDF5's
# release tarball has "./hdf5-2.3.0/..."), so the prefix folder is found after extraction, as
# Bazel's strip_prefix finds it, not by a count of path components.
P="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("strip_prefix", ""))' "$2/source.json")"
[ -n "$P" ] || { echo "::error::layout.sh: $2/source.json has no strip_prefix"; exit 2; }
T="$3.extract"
rm -rf "$T"; mkdir -p "$T"
tar -xzf - -C "$T" < "$1"
[ -d "$T/$P" ] || { echo "::error::layout.sh: $(basename "$1") has no $P folder"; exit 2; }
mv "$T/$P" "$3"
rm -rf "$T"
cp -R "$2/overlay/." "$3/"
# The entry's patches, in source.json's order, each with its patch_strip and no fuzz, after the
# overlay (Bazel lays the overlay in first). Their hashes are the hash gate's to check.
python3 -I -c 'import json, sys; print("\n".join(json.load(open(sys.argv[1])).get("patches", {})))' "$2/source.json" > "$3.patches"
S="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("patch_strip", 0))' "$2/source.json" | tr -d '\r')"
np=0
while IFS= read -r p || [ -n "$p" ]; do
  p="${p%$'\r'}"
  [ -n "$p" ] || continue
  [ -f "$2/patches/$p" ] || { echo "::error::layout.sh: source.json names patches/$p, which $2 lacks"; exit 2; }
  patch -d "$3" -p"$S" -F 0 -i "$(cd "$2/patches" && pwd)/$p" > /dev/null \
    || { echo "::error::layout.sh: patches/$p does not apply"; exit 2; }
  np=$((np + 1))
done < "$3.patches"
rm -f "$3.patches"
cmp "$2/MODULE.bazel" "$3/MODULE.bazel"
n=$(find "$2/overlay" -type f | wc -l | tr -d ' ')
echo "layout.sh: $3 from $(basename "$1"), $n overlay files and $np patches; its MODULE.bazel is the entry's"
