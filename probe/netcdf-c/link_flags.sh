#!/bin/bash
# link_flags.sh OUT: the files in which HDF5 and netcdf-c hand their own link flags to a program, as
# this row's toolchain makes them: HDF5's //:link_libs and netcdf-c's //:linkopts. Run in the consumer
# folder. Prints each, writes them to OUT, and on msvc fails unless HDF5's holds -lshlwapi alone and
# netcdf-c's is empty: no link reads them there (both modules name their .lib files themselves), so no
# link would show a wrong one. On the other toolchains each link reads them, and they are only shown.
# Reads W, BZL, KIND and USE_BAZEL_VERSION.
set -euo pipefail
[ $# = 1 ] || { echo "usage: link_flags.sh OUT"; exit 2; }
OUT=$1; bad=0
: > "$OUT"
# The consumer names only netcdf-c, so HDF5 goes by its canonical name: hdf5~ on Bazel 7, hdf5+ since.
H="@@hdf5+//:link_libs"
[ "${USE_BAZEL_VERSION%%.*}" != 7 ] || H="@@hdf5~//:link_libs"
# shellcheck disable=SC2086
$BZL build "$H" @netcdf-c//:linkopts > "$W/link-flags-build.txt" 2>&1 < /dev/null \
  || { tr -d '\r' < "$W/link-flags-build.txt" | tail -30; echo "::error::the link flags' files did not build"; exit 1; }
ER="$(bash "$W/probe/ask.sh" info execution_root)"
for x in "hdf5 $H -lshlwapi" "netcdf-c @netcdf-c//:linkopts "; do
  IFS=' ' read -r n t want <<< "$x"
  f="$(bash "$W/probe/ask.sh" cquery --output=files "$t")"
  [ -f "$ER/$f" ] || { echo "::error::$t: no one file ('$f')"; exit 1; }
  got="$(tr -d '\r' < "$ER/$f" | tr '\n' ' ' | sed -E 's/^ +//; s/ +$//')"
  echo "$n: ${got:-(empty)}" | tee -a "$OUT"
  if [ "$KIND" = msvc ] && [ "$got" != "$want" ]; then
    echo "::error::$n's link flags are '${got:-(empty)}', expected '${want:-(empty)}' on msvc"; bad=1
  fi
done
exit $bad
