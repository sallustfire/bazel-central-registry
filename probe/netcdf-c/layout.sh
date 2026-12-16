#!/bin/bash
# The HDF5 probe's (ci-probe/hdf5-2.3.0-r9), unchanged but for this line.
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
cmp "$2/MODULE.bazel" "$3/MODULE.bazel"
n=$(find "$2/overlay" -type f | wc -l | tr -d ' ')
echo "layout.sh: $3 from $(basename "$1") and $n overlay files; its MODULE.bazel is the entry's"
