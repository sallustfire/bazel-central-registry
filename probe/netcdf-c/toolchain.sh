#!/bin/bash
# toolchain.sh KIND ROLE DIR: give the Bazel tree in DIR the row's toolchain, and write the
# probe's settings into DIR/.bazelrc (appended, after a marker line). The HDF5 probe's
# (ci-probe/hdf5-2.3.0-r9), unchanged but for this comment; it came from the xz probe's
# (ci-probe/xz-5.8.5-r4), with its clang-cl kind left out. The netcdf-c probe uses the consumer role
# only, with the kinds msvc, mingw and mingw-gcc; the other roles and kinds stay as the HDF5 probe
# has them, where "hdf5" below reads as the module under test.
#
# KIND: msvc, apple and gnu use Bazel's own C toolchain for the machine and add nothing.
#   mingw: the llvm module's hermetic clang and lld for x86_64-w64-windows-gnu
#   (llvm_mingw_toolchain.bazel), with Bazel's host C++ toolchain detection off, and the llvm
#   module's Windows platform as target and execution platform.
#   mingw-gcc: Bazel's own MinGW-w64 GCC toolchain (MSYS2's GCC, from BAZEL_SH), the floor row's,
#   wired by mingw_gcc.sh: bazel_tools' cc_configure extension, a platform with x86_64, windows and
#   bazel_tools' mingw constraint as target and execution platform, and -static on every link.
# ROLE: consumer, a fresh module that depends on hdf5 (the probe's consumer/ folder); root, HDF5's
#   own tree as the root module (a bcr_test_module task with module_path ""); dep, HDF5's tree read
#   by a test module through local_path_override (no .bazelrc: Bazel reads the root's); test, the
#   test module itself.
#
# Where they go:
# - mingw: consumer, root and dep get the toolchain lines. test gets only the llvm bazel_dep, for
#   the @llvm platform its .bazelrc names: a second copy of the toolchain tags, beside those of the
#   tree it reads through local_path_override, makes the llvm extension declare each toolchain
#   twice, which Bazel 10.0.0rc4 refuses ("conflicts with existing toolchain rule"; xz probe).
# - mingw-gcc: consumer, root and test get mingw_gcc.sh's lines, after the probe's settings; dep gets
#   nothing. mingw_gcc.sh adds a bazel_dep on platforms at PLATFORMS_VERSION where the tree has none,
#   which the caller gives as the version the row's graph resolves anyway.
#
# - m4 (ci-probe/netcdf-c-4.10.1-mingw-gcc-m4-msvcrt only): consumer, root and test, of every kind,
#   get m4_override.sh's single_version_override of m4 1.4.21.bcr.8, unless M4_OVERRIDE is 0.
#
# Reads W (the probe's work folder: W/probe holds this file's neighbours) and PIN_REGISTRY, and for
# mingw-gcc PLATFORMS_VERSION, from the environment; M4_OVERRIDE, when set.
set -eu
[ $# = 3 ] || { echo "usage: toolchain.sh KIND ROLE DIR"; exit 2; }
KIND=$1; ROLE=$2; D=$3
case "$KIND" in msvc|apple|gnu|mingw|mingw-gcc) ;; *) echo "::error::toolchain.sh: unknown kind $KIND"; exit 2 ;; esac
case "$ROLE" in consumer|root|dep|test) ;; *) echo "::error::toolchain.sh: unknown role $ROLE"; exit 2 ;; esac
[ -f "$D/MODULE.bazel" ] || { echo "::error::toolchain.sh: no MODULE.bazel in $D"; exit 2; }
M="$D/MODULE.bazel"
if [ "$KIND" = mingw ]; then
  if [ "$ROLE" = test ]; then
    DEP="$(grep -xE 'bazel_dep\(name = "llvm", version = "[^"]+"\)' "$W/probe/llvm_mingw_toolchain.bazel")" \
      || { echo "::error::toolchain.sh: no llvm bazel_dep line in llvm_mingw_toolchain.bazel"; exit 2; }
    printf '\n%s\n' "$DEP" >> "$M"
  else
    { echo; cat "$W/probe/llvm_mingw_toolchain.bazel"; } >> "$M"
  fi
fi
[ "$ROLE" != dep ] || exit 0
{
  echo
  echo "# Added by the CI probe."
  echo "common --registry=$PIN_REGISTRY"
  echo "common --registry=https://bcr.bazel.build"
  if [ "$ROLE" = consumer ]; then echo "common --lockfile_mode=update"; else echo "common --lockfile_mode=off"; fi
  echo "build --verbose_failures"
  if [ "$KIND" = mingw ]; then
    echo "common --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1"
    echo "common --platforms=@llvm//platforms:windows_x86_64"
    echo "common --extra_execution_platforms=@llvm//platforms:windows_x86_64"
  fi
} >> "$D/.bazelrc"
if [ "$KIND" = mingw-gcc ]; then
  bash "$W/probe/mingw_gcc.sh" wire "$D" "${PLATFORMS_VERSION:?PLATFORMS_VERSION is not set}"
fi
# This branch's addition (ci-probe/netcdf-c-4.10.1-mingw-gcc-m4-msvcrt): every root module, of every
# kind, gets m4 1.4.21.bcr.8 with its USES_MSVCRT from a check compiled for the target
# (m4_override.sh), unless M4_OVERRIDE is 0 (m4_msvcrt.sh's released variant).
if [ "${M4_OVERRIDE:-1}" != 0 ]; then
  bash "$W/probe/m4_override.sh" "$D" > /dev/null
fi
echo "toolchain.sh: $KIND, $ROLE: $D"
