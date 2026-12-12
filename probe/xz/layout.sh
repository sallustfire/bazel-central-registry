#!/bin/bash
# layout.sh TARBALL ENTRY DEST: xz's module root as the registry serves it, in DEST, a new folder:
# the release tarball with its top folder stripped, and ENTRY/overlay (the registry entry's overlay
# files) laid in. ENTRY/MODULE.bazel must then equal the root's MODULE.bazel. Each tree that a step
# runs Bazel in is laid out afresh, so that nothing an earlier step added is in it. The overlay's
# hashes are the source job's hash gate's to check.
set -eu
[ $# = 3 ] || { echo "usage: layout.sh TARBALL ENTRY DEST"; exit 2; }
[ ! -e "$3" ] || { echo "::error::layout.sh: $3 exists already"; exit 2; }
[ -d "$2/overlay" ] || { echo "::error::layout.sh: $2 has no overlay folder"; exit 2; }
mkdir -p "$3"
tar -xzf "$1" -C "$3" --strip-components=1
cp -R "$2/overlay/." "$3/"
cmp "$2/MODULE.bazel" "$3/MODULE.bazel"
n=$(find "$2/overlay" -type f | wc -l | tr -d ' ')
echo "layout.sh: $3 from $(basename "$1") and $n overlay files; its MODULE.bazel is the entry's"
