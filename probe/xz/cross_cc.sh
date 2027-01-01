#!/bin/bash
# cross_cc.sh: the host's cc, or, when the command line has -DXZ_PROBE_CROSS=TRIPLET, that cross GCC,
# which links with its own ld and has no libstdc++ here. Bazel's own toolchain is configured with this
# as CC, so that --copt and --linkopt (which reach the target's configuration alone) pick the target's
# compiler while build tools still get the host's. That toolchain may ask for lld and give -B for the
# folder of its compiler, which is this file's, so the host's cc is given its own, where ld.lld is.
CROSS=; A=()
for a in "$@"; do
  case "$a" in
    -DXZ_PROBE_CROSS=*) CROSS="${a#*=}-" ;;
    -fuse-ld=*|-lstdc++) ;;
    *) A+=("$a") ;;
  esac
done
[ -n "$CROSS" ] || exec /usr/bin/gcc -B/usr/bin "$@"
exec "/usr/bin/${CROSS}gcc" "${A[@]}"
