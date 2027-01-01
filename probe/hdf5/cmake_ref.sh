#!/bin/bash
# cmake_ref.sh KIND TARBALL OUT: upstream HDF5's own CMake configure of the release tarball, on this
# runner, with the toolchain the row's Bazel build uses; its H5pubconf.h lands at OUT/H5pubconf.h.
#
# The configure is the one the module's reference header came from (CMake 3.28.3):
#   cmake -S src -B build -DHDF5_BUILD_CPP_LIB=ON -DHDF5_BUILD_HL_LIB=ON
# with upstream's defaults for every other option (zlib, szip, thread safety off; threads on), no
# install prefix, and Ninja as the generator. CMake and Ninja are the versions the setup step put
# on PATH (CMAKE_VERSION in the workflow); the configure checks their versions.
#
# KIND picks the compiler, as the Bazel row's toolchain has it:
# - gnu (Linux): BAZEL_CC, the absolute compiler path of the consumer's C compile in Bazel's action
#   graph (the auto-configured toolchain's gcc), and the g++ beside it for C++ (Bazel's Unix toolchain
#   drives C++ with gcc too; the two share one install).
# - apple (macOS): /usr/bin/clang and /usr/bin/clang++, Xcode's, which Bazel's local toolchain wraps.
# - msvc (Windows cl.exe): cl.exe from Visual Studio's x64 environment (vcvars64.bat under BAZEL_VC),
#   the newest toolset, which is the one Bazel's MSVC toolchain picks under BAZEL_VC.
# - mingw-gcc (Windows): MSYS2's C:/msys64/mingw64/bin/gcc.exe and g++.exe, the GCC that Bazel's own
#   MinGW-w64 toolchain runs (its folder is first on PATH, from the install step).
# - mingw (Windows): the llvm module's hermetic clang, through TOOLCHAIN_FILE, which
#   cmake_toolchain.py wrote from the consumer's own compile and link actions.
# Prints the compilers CMake took, from its cache, for the log and the step summary.
#
# The configure runs with --log-level=VERBOSE, which adds upstream's own line with the libraries it links
# the C library to (LINK_LIBS=...), for answers.py.
#
# Reads W (work folder), BAZEL_CC (gnu), BAZEL_VC (msvc), TOOLCHAIN_FILE (mingw), CMAKE_VERSION and
# HDF5_VERSION.
set -euo pipefail
[ $# = 3 ] || { echo "usage: cmake_ref.sh KIND TARBALL OUT"; exit 2; }
KIND=$1; TARBALL=$2; OUT=$3
[ ! -e "$OUT" ] || { echo "::error::cmake_ref.sh: $OUT exists already"; exit 2; }
# The release tarball's entries are "./hdf5-VERSION/...": the source folder is found by name.
N="hdf5-${HDF5_VERSION:?}"
mkdir -p "$OUT/extract"
tar -xzf "$TARBALL" -C "$OUT/extract"
[ -f "$OUT/extract/$N/CMakeLists.txt" ] || { echo "::error::no $N/CMakeLists.txt in $TARBALL"; exit 1; }
mv "$OUT/extract/$N" "$OUT/src"
# Both are taken from PATH now, before the msvc branch lays Visual Studio's folders (which hold a
# CMake of their own) ahead of them.
CMAKE_BIN="$(command -v cmake)"; NINJA_BIN="$(command -v ninja)"
# cmake.exe on Windows reads -DCMAKE_MAKE_PROGRAM as a Windows path, and path conversion is off in
# the workflow: give it C:/... with .exe, not Git Bash's /c/....
if [ "${RUNNER_OS:-}" = Windows ]; then
  NINJA_BIN="$(cygpath -m "$NINJA_BIN")"
  case "$NINJA_BIN" in *.exe) ;; *) NINJA_BIN="$NINJA_BIN.exe" ;; esac
  [ -f "$NINJA_BIN" ] || { echo "::error::no $NINJA_BIN"; exit 1; }
fi
GOT="$("$CMAKE_BIN" --version | sed -n 1p | tr -d '\r')"
[ "$GOT" = "cmake version ${CMAKE_VERSION:?}" ] || { echo "::error::cmake on PATH is '$GOT', not $CMAKE_VERSION"; exit 1; }
echo "cmake: $CMAKE_BIN: $GOT; ninja: $NINJA_BIN: $("$NINJA_BIN" --version | tr -d '\r')"
A=(-G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA_BIN" -DHDF5_BUILD_CPP_LIB=ON -DHDF5_BUILD_HL_LIB=ON)
case "$KIND" in
  gnu)
    [ -n "${BAZEL_CC:-}" ] && [ -x "$BAZEL_CC" ] || { echo "::error::BAZEL_CC '${BAZEL_CC:-}' is not a program"; exit 1; }
    CXX="$(dirname "$BAZEL_CC")/$(basename "$BAZEL_CC" | sed 's/gcc/g++/; s/^cc$/c++/; s/clang$/clang++/')"
    [ -x "$CXX" ] || { echo "::error::no C++ compiler beside $BAZEL_CC ($CXX)"; exit 1; }
    A+=(-DCMAKE_C_COMPILER="$BAZEL_CC" -DCMAKE_CXX_COMPILER="$CXX")
    ;;
  apple)
    A+=(-DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++)
    ;;
  mingw-gcc)
    A+=(-DCMAKE_C_COMPILER=C:/msys64/mingw64/bin/gcc.exe -DCMAKE_CXX_COMPILER=C:/msys64/mingw64/bin/g++.exe)
    ;;
  mingw)
    [ -f "${TOOLCHAIN_FILE:-}" ] || { echo "::error::no toolchain file '${TOOLCHAIN_FILE:-}'"; exit 1; }
    A+=(-DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE")
    ;;
  msvc)
    # Visual Studio's x64 environment, read from vcvars64.bat through cmd.exe, laid into this shell:
    # PATH (cl.exe and link.exe first), INCLUDE, LIB and LIBPATH. Path conversion is off in the
    # workflow (MSYS_NO_PATHCONV), so cmd.exe gets /c as written.
    VC="$(cygpath -u "${BAZEL_VC:?}")"
    [ -f "$VC/Auxiliary/Build/vcvars64.bat" ] || { echo "::error::no vcvars64.bat under $BAZEL_VC"; exit 1; }
    printf '@call "%s" >nul\r\n@set\r\n' "$(cygpath -w "$VC/Auxiliary/Build/vcvars64.bat")" > "$OUT/vcvars.bat"
    cmd.exe /c "$(cygpath -w "$OUT/vcvars.bat")" > "$OUT/vcvars.env" || { echo "::error::vcvars64.bat failed"; exit 1; }
    while IFS='=' read -r k v; do
      v="${v%$'\r'}"
      case "$k" in
        Path|PATH) PATH="$(cygpath -u -p "$v"):$PATH" ;;
        INCLUDE|LIB|LIBPATH|VCToolsInstallDir|VCToolsVersion|WindowsSdkDir|WindowsSDKVersion|VCINSTALLDIR|VSINSTALLDIR|UCRTVersion|UniversalCRTSdkDir)
          export "$k=$v" ;;
      esac
    done < "$OUT/vcvars.env"
    export PATH
    command -v cl.exe > /dev/null || { echo "::error::no cl.exe on PATH after vcvars64.bat"; exit 1; }
    echo "cl.exe: $(command -v cl.exe); VCToolsVersion ${VCToolsVersion:-?}"
    A+=(-DCMAKE_C_COMPILER=cl.exe -DCMAKE_CXX_COMPILER=cl.exe)
    ;;
  *) echo "::error::cmake_ref.sh: unknown kind $KIND"; exit 2 ;;
esac
rc=0
"$CMAKE_BIN" --log-level=VERBOSE -S "$OUT/src" -B "$OUT/build" "${A[@]}" > "$OUT/configure.txt" 2>&1 || rc=$?
grep -E '^CMAKE_(C|CXX)_COMPILER(_TARGET)?:|^CMAKE_AR:|^CMAKE_GENERATOR:|^CMAKE_INSTALL_PREFIX:' "$OUT/build/CMakeCache.txt" 2>/dev/null | tee "$OUT/compilers.txt" || true
if [ "$rc" != 0 ]; then
  tail -60 "$OUT/configure.txt"
  echo "::error::upstream's CMake configure failed (exit $rc)"
  exit 1
fi
grep -E 'The (C|CXX) compiler identification|Check for working (C|CXX) compiler:' "$OUT/configure.txt" | tr -d '\r' | tee -a "$OUT/compilers.txt" || true
H="$OUT/build/src/H5pubconf.h"
[ -f "$H" ] || { echo "::error::the configure wrote no $H"; exit 1; }
tr -d '\r' < "$H" > "$OUT/H5pubconf.h"
echo "cmake_ref.sh: $KIND: $OUT/H5pubconf.h, $(grep -cE '^#define|#undef' "$OUT/H5pubconf.h") macro lines"
