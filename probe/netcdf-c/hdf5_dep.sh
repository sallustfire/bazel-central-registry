#!/bin/bash
# hdf5_dep.sh KIND TARBALL PREFIX: HDF5 2.3.0, the release the module's graph resolves, built by
# upstream's CMake from GitHub's release tarball (checked by the caller) and installed in PREFIX,
# for netcdf-c's own configure or CMake to find. Its version matters: netcdf-c's checks read
# H5_VERS_MAJOR (2.x), H5_HAVE_ZLIB_H, and link H5Dread_chunk2, H5Pset_fapl_ros3 and others, so a
# packaged HDF5 of another release could change slots that a 2.3.0 build would not.
#
# Built as the module's HDF5 is: zlib on (netcdf-c's configure stops without it; the module turns
# HDF5's zlib flag on), the high-level library on, szip and the read-only S3 driver off (upstream's
# default), no C++, Fortran, Java, tools, tests or examples. Shared, so that configure's and CMake's
# link checks need no list of HDF5's own system libraries, and its programs find hdf5.dll in
# PREFIX/bin (configure runs its size checks).
#
# KIND picks the compiler:
# - gnu (Linux): CC, or gcc. zlib from the system.
# - mingw-gcc, mingw (Windows): MSYS2's C:/msys64/mingw64/bin/gcc.exe (mingw_gcc.sh install puts it
#   there), with MSYS2's own zlib (deps.sh). On the mingw row netcdf-c's configure then runs the
#   hermetic clang against this HDF5: its checks only compile against HDF5's headers and link its
#   import library.
# - msvc (Windows): cl.exe from Visual Studio's x64 environment (env.sh), zlib from vcpkg's x64-windows
#   tree (deps.sh).
# Reads W, CMAKE_VERSION, BAZEL_VC (msvc), VCPKG_TREE (msvc: deps.sh's vcpkg install tree).
set -euo pipefail
[ $# = 3 ] || { echo "usage: hdf5_dep.sh KIND TARBALL PREFIX"; exit 2; }
KIND=$1; TARBALL=$2; PREFIX=$3
. "$(dirname "$0")/env.sh"
B="$PREFIX.build"
[ ! -e "$B" ] || { echo "::error::hdf5_dep.sh: $B exists already"; exit 2; }
mkdir -p "$B/extract"
tar -xzf - -C "$B/extract" < "$TARBALL"
[ -f "$B/extract/hdf5-2.3.0/CMakeLists.txt" ] || { echo "::error::no hdf5-2.3.0/CMakeLists.txt in $TARBALL"; exit 1; }
cmake_tools
A=(-G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA_BIN" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX"
   -DBUILD_SHARED_LIBS=ON -DBUILD_STATIC_LIBS=OFF -DBUILD_TESTING=OFF
   -DHDF5_BUILD_HL_LIB=ON -DHDF5_BUILD_CPP_LIB=OFF -DHDF5_BUILD_FORTRAN=OFF -DHDF5_BUILD_JAVA=OFF
   -DHDF5_BUILD_TOOLS=OFF -DHDF5_BUILD_EXAMPLES=OFF -DHDF5_BUILD_UTILS=OFF
   -DHDF5_ENABLE_ZLIB_SUPPORT=ON -DHDF5_ENABLE_SZIP_SUPPORT=OFF -DHDF5_ENABLE_ROS3_VFD=OFF)
case "$KIND" in
  gnu)
    A+=(-DCMAKE_C_COMPILER="${CC:-gcc}")
    ;;
  mingw-gcc|mingw)
    msys2_path
    A+=(-DCMAKE_C_COMPILER=C:/msys64/mingw64/bin/gcc.exe -DZLIB_ROOT=C:/msys64/mingw64)
    ;;
  msvc)
    msvc_env "$B"
    [ -d "${VCPKG_TREE:-}" ] || { echo "::error::no vcpkg tree '${VCPKG_TREE:-}' (deps.sh)"; exit 1; }
    A+=(-DCMAKE_C_COMPILER=cl.exe -DZLIB_ROOT="$(cygpath -m "$VCPKG_TREE")")
    ;;
  *) echo "::error::hdf5_dep.sh: unknown kind $KIND"; exit 2 ;;
esac
rc=0
"$CMAKE_BIN" -S "$B/extract/hdf5-2.3.0" -B "$B/build" "${A[@]}" > "$B/configure.txt" 2>&1 || rc=$?
[ "$rc" = 0 ] || { tail -60 "$B/configure.txt"; echo "::error::HDF5's CMake configure failed (exit $rc)"; exit 1; }
"$CMAKE_BIN" --build "$B/build" > "$B/build.txt" 2>&1 || rc=$?
[ "$rc" = 0 ] || { tail -60 "$B/build.txt"; echo "::error::HDF5's build failed (exit $rc)"; exit 1; }
"$CMAKE_BIN" --install "$B/build" > "$B/install.txt" 2>&1 || rc=$?
[ "$rc" = 0 ] || { tail -30 "$B/install.txt"; echo "::error::HDF5's install failed (exit $rc)"; exit 1; }
H="$PREFIX/include/H5pubconf.h"
[ -f "$H" ] || { echo "::error::no $H after the install"; exit 1; }
grep -qE '^#define H5_HAVE_ZLIB_H 1' "$H" || { echo "::error::HDF5 was built without zlib ($H)"; exit 1; }
grep -qE '^#define H5_VERSION "2\.3\.0"' "$H" || { echo "::error::$H is not HDF5 2.3.0"; exit 1; }
grep -E '^CMAKE_C_COMPILER:|^ZLIB_(LIBRARY|INCLUDE_DIR)[A-Z_]*:' "$B/build/CMakeCache.txt" | tr -d '\r' || true
echo "hdf5_dep.sh: $KIND: HDF5 2.3.0 in $PREFIX ($(find "$PREFIX/lib" "$PREFIX/bin" -maxdepth 1 -iname '*hdf5*' 2>/dev/null | wc -l) library files)"
