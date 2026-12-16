#!/bin/bash
# cmake_ref.sh KIND TARBALL DEPS OUT: upstream netcdf-c 4.10.1's own CMake configure, in a fresh copy of
# the release tarball, on this runner, with the module's switches and the row's compiler. Writes
# OUT/config.h (from config.h.cmake.in), OUT/netcdf_meta.h and OUT/netcdf_dispatch.h (carriage returns
# dropped), and keeps CMake's console output, cache and configure log beside them. Configure only:
# nothing is built.
#
# CMake is upstream's only build for Microsoft's compiler (INSTALL.md), and the module's MSVC answers
# come from its template (config_msvc.h.in, the _MSC_VER block); so the msvc row's reference is this.
# The module's switches as CMake options (the decided defaults, and what the module's graph has):
#   BUILD_SHARED_LIBS=OFF               the module builds a static library; CMake then leaves its
#                                       plugins off (NETCDF_ENABLE_PLUGINS needs shared libraries),
#                                       as the module has them.
#   NETCDF_ENABLE_ERANGE_FILL=OFF       the module follows configure (off). CMake's own default is
#                                       the string AUTO, which CMake reads as on (a slip upstream).
#   NETCDF_ENABLE_FILTER_ZSTD=OFF, NETCDF_ENABLE_FILTER_BLOSC=OFF, NETCDF_ENABLE_FILTER_BZ2=OFF
#                                       none of zstd, blosc or bzip2 is in the module's graph; a
#                                       runner that has one would otherwise turn it on.
#   (szip) The module has none either, but NETCDF_ENABLE_FILTER_SZIP=OFF stops CMake itself against
#                                       an HDF5 2.x CMake package: liblib/CMakeLists.txt then sets a
#                                       property on HDF5's ALIAS target HDF5::HDF5 ("set_target_
#                                       properties can not be used on an ALIAS target", rehearsed on
#                                       Linux, 2026-12-15). So it stays at its default, and szip stays
#                                       off because neither HDF5 nor the runner has libsz: this
#                                       script fails if CMake finds one.
# Everything else is CMake's default, which the decided defaults take where the two builds part:
# mmap on where the checks find it (not on Windows), 16 MiB chunks; HDF5, DAP2 and DAP4, byte-range,
# NCZarr with zip, libxml2, quantize on; logging, S3 and parallel I/O off. CMake's default build type
# is left as upstream has it: it changes compile flags, not what the checks find.
# Libraries: HDF5 2.3.0 from hdf5_dep.sh under DEPS, and curl, libxml2, libzip and zlib from deps.sh
# (DEPS, the system, or vcpkg's tree), found through CMAKE_PREFIX_PATH.
#
# KIND picks the compiler:
# - msvc (Windows): cl.exe from Visual Studio's x64 environment (vcvars64.bat under BAZEL_VC), the
#   newest toolset, which is the one Bazel's MSVC toolchain picks under BAZEL_VC. Libraries from
#   VCPKG_TREE, vcpkg's x64-windows install tree. zlib is named to CMake as ZLIB_LIBRARY: netcdf-c
#   4.10.1 ships its own cmake/modules/FindZLIB.cmake, which shadows CMake's and searches only the
#   names z, zlib, zdll, zlib1, zlibd and zlibd1, with no "lib" prefix under MSVC; vcpkg's zlib 1.4
#   port installs lib/libz.lib (run 49717208534, 2026-12-16), so that module finds nothing and
#   dependencies.cmake stops ("HDF5 Requires ZLIB, but cannot find libz"). CMake's own FindZLIB,
#   which hdf5_dep.sh's HDF5 build uses, adds the "lib" prefix on Windows and finds libz.lib. The
#   file named here is the one release import library in VCPKG_TREE/lib under any of CMake's own
#   zlib names, and must be the file HDF5's build linked (DEPS.build's CMake cache), so that
#   upstream's checks link the same zlib. It changes only where zlib is found, not whether: both of
#   dependencies.cmake's zlib lookups (HDF5's zlib, and ENABLE_ZLIB for the deflate filter) take
#   the named file. A tree with no zlib import library stops this script, as it stopped CMake.
#   The install prefix is named too, as C:/Program Files/netCDF, the default for a 64-bit build.
#   Nothing is installed; the prefix reaches the headers only through NETCDF_PLUGIN_SEARCH_PATH
#   (and NETCDF_PLUGIN_INSTALL_DIR, which no source reads), and allowed_differences.json names
#   that value exactly. CMake searches it for packages, as it would its default. Left to CMake, the
#   prefix is a guess made before the compiler is known (CMakeGenericSystem.cmake's
#   GetDefaultWindowsPrefixBase): under Ninja, with no generator platform and no "amd64" in LIB, it
#   takes the 32-bit folder, "C:/Program Files (x86)/netCDF" (run 49747157042), for this 64-bit
#   cl.exe.
# - gnu (Linux): CC, or gcc; the system's libraries. For a rehearsal of this script off Windows.
#
# Reads W, CMAKE_VERSION, CC (gnu), BAZEL_VC and VCPKG_TREE (msvc).
set -euo pipefail
[ $# = 4 ] || { echo "usage: cmake_ref.sh KIND TARBALL DEPS OUT"; exit 2; }
KIND=$1; TARBALL=$2; DEPS=$3; OUT=$4
. "$(dirname "$0")/env.sh"
[ ! -e "$OUT" ] || { echo "::error::cmake_ref.sh: $OUT exists already"; exit 2; }
[ -f "$DEPS/include/H5pubconf.h" ] || { echo "::error::no HDF5 under $DEPS (hdf5_dep.sh)"; exit 1; }
mkdir -p "$OUT/extract"
tar -xzf - -C "$OUT/extract" < "$TARBALL"
[ -f "$OUT/extract/netcdf-c-4.10.1/CMakeLists.txt" ] || { echo "::error::no netcdf-c-4.10.1/CMakeLists.txt in $TARBALL"; exit 1; }
mv "$OUT/extract/netcdf-c-4.10.1" "$OUT/src"
cmake_tools
SWITCHES=(-DBUILD_SHARED_LIBS=OFF -DNETCDF_ENABLE_ERANGE_FILL=OFF
  -DNETCDF_ENABLE_FILTER_ZSTD=OFF -DNETCDF_ENABLE_FILTER_BLOSC=OFF -DNETCDF_ENABLE_FILTER_BZ2=OFF)
echo "CMake switches: ${SWITCHES[*]}"
A=(-G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA_BIN" "${SWITCHES[@]}")
case "$KIND" in
  gnu)
    A+=(-DCMAKE_C_COMPILER="${CC:-gcc}" -DCMAKE_PREFIX_PATH="$DEPS")
    ;;
  msvc)
    msvc_env "$OUT"
    [ -d "${VCPKG_TREE:-}" ] || { echo "::error::no vcpkg tree '${VCPKG_TREE:-}' (deps.sh)"; exit 1; }
    VT="$(cygpath -m "$VCPKG_TREE")"
    # vcpkg's zlib import library, by CMake's own FindZLIB names (3.28, with its "lib" prefix on
    # Windows); exactly one must be there.
    ZL=()
    for n in z zlib zdll zlib1 zlibstatic zlibwapi zlibvc zlibstat; do
      for p in "" lib; do
        if [ -f "$VT/lib/$p$n.lib" ]; then ZL+=("$VT/lib/$p$n.lib"); fi
      done
    done
    [ "${#ZL[@]}" = 1 ] || { echo "::error::want one zlib import library in $VT/lib, found ${#ZL[@]}: ${ZL[*]:-none}"; exit 1; }
    # The same file HDF5's build linked (hdf5_dep.sh, CMake's FindZLIB, release library).
    HC="$DEPS.build/build/CMakeCache.txt"
    [ -f "$HC" ] || { echo "::error::no HDF5 build cache $HC (hdf5_dep.sh)"; exit 1; }
    HZ="$(sed -n 's/^ZLIB_LIBRARY_RELEASE:FILEPATH=//p; s/^ZLIB_LIBRARY:FILEPATH=//p' "$HC" | tr -d '\r' | grep -v NOTFOUND | head -1 || true)"
    HZM="$(cygpath -m "$HZ" 2>/dev/null || echo "$HZ")"
    # Windows paths: compared without case.
    [ -n "$HZ" ] && [ "${HZM,,}" = "${ZL[0],,}" ] \
      || { echo "::error::HDF5 linked zlib '${HZ:-none}', not ${ZL[0]}"; exit 1; }
    echo "zlib for upstream's CMake: ${ZL[0]} (HDF5's too)"
    A+=(-DCMAKE_C_COMPILER=cl.exe -DCMAKE_CXX_COMPILER=cl.exe -DCMAKE_PREFIX_PATH="$(cygpath -m "$DEPS");$VT"
        -DZLIB_LIBRARY="${ZL[0]}" -DCMAKE_INSTALL_PREFIX="C:/Program Files/netCDF")
    ;;
  *) echo "::error::cmake_ref.sh: unknown kind $KIND"; exit 2 ;;
esac
rc=0
"$CMAKE_BIN" -S "$OUT/src" -B "$OUT/build" "${A[@]}" > "$OUT/configure.txt" 2>&1 || rc=$?
grep -E '^CMAKE_(C|CXX)_COMPILER:|^CMAKE_GENERATOR:|^CMAKE_BUILD_TYPE:|^HDF5_(C_LIBRARY|DIR|C_INCLUDE_DIR)[A-Za-z_]*:|^CURL_(LIBRARY|INCLUDE_DIR)[A-Z_]*:|^LIBXML2_(LIBRARY|INCLUDE_DIR):|^Zip_(LIBRARY|INCLUDE_DIR)[A-Z_]*:|^ZLIB_(LIBRARY|INCLUDE_DIR)[A-Z_]*:' \
  "$OUT/build/CMakeCache.txt" 2>/dev/null | tr -d '\r' | tee "$OUT/compilers.txt" || true
if [ "$rc" != 0 ]; then
  tail -60 "$OUT/configure.txt"
  echo "::error::upstream's CMake configure failed (exit $rc)"
  exit 1
fi
grep -E 'The (C|CXX) compiler identification|Check for working C compiler:' "$OUT/configure.txt" | tr -d '\r' | tee -a "$OUT/compilers.txt" || true
sed -n '/Configuration Summary/,$p' "$OUT/configure.txt" | tr -d '\r' | head -80 > "$OUT/summary.txt" || true
if grep -qE '^Szip_(FOUND|LIBRARY):[A-Z]+=[^N]' "$OUT/build/CMakeCache.txt" 2>/dev/null \
  || grep -qE '^ *SZIP Support: *yes' "$OUT/summary.txt"; then
  echo "::error::CMake found a libsz on this runner, which the module's graph has not"; exit 1
fi
for f in config.h include/netcdf_meta.h include/netcdf_dispatch.h; do
  [ -f "$OUT/build/$f" ] || { echo "::error::CMake wrote no $f"; exit 1; }
  tr -d '\r' < "$OUT/build/$f" > "$OUT/$(basename "$f")"
done
echo "cmake_ref.sh: $KIND: $OUT/config.h, $(grep -cE '^#define' "$OUT/config.h") defines"
