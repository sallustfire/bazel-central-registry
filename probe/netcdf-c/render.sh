#!/bin/bash
# render.sh OUT: the module's three configured headers, as this row's Bazel renders them with this
# row's toolchain, copied into OUT (carriage returns dropped): config.h (@netcdf-c//:config_h, from
# config.h.in, with the _MSC_VER block for Microsoft's compilers), netcdf_meta.h and
# netcdf_dispatch.h (@netcdf-c//include:netcdf_meta_h, :netcdf_dispatch_h). Run in the consumer
# folder. Reads BZL (the row's bazelisk command line).
set -euo pipefail
[ $# = 1 ] || { echo "usage: render.sh OUT"; exit 2; }
OUT=$1
mkdir -p "$OUT"
T=(@netcdf-c//:config_h @netcdf-c//include:netcdf_meta_h @netcdf-c//include:netcdf_dispatch_h)
rc=0
# shellcheck disable=SC2086
$BZL build "${T[@]}" > "$OUT/render-build.txt" 2>&1 || rc=$?
tr -d '\r' < "$OUT/render-build.txt" | tail -20
[ "$rc" = 0 ] || { echo "::error::the render of netcdf-c's headers failed (exit $rc)"; exit 1; }
for t in "${T[@]}"; do
  # shellcheck disable=SC2086
  F="$($BZL cquery --output=files "$t" 2>/dev/null | tr -d '\r')"
  [ -f "$F" ] || { echo "::error::no output file for $t ('$F')"; exit 1; }
  # shellcheck disable=SC2094
  tr -d '\r' < "$F" > "$OUT/$(basename "$F")"
done
for f in config.h netcdf_meta.h netcdf_dispatch.h; do
  [ -s "$OUT/$f" ] || { echo "::error::render.sh: no $f"; exit 1; }
done
echo "render.sh: $OUT: config.h ($(grep -cE '^#define' "$OUT/config.h") defines), netcdf_meta.h, netcdf_dispatch.h"
