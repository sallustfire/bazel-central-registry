#!/bin/bash
# mingw_deps.sh KIND DIR: give the root module in DIR (a consumer, a root tree or the test module)
# the dependency fixes that the MinGW rows need and that no registry release carries yet. Probe
# only: none of this is in the module's entry, and each fix belongs to its dependency.
#
# mingw and mingw-gcc:
# - curl 8.23.0.bcr.1 from bazelbuild/bazel-central-registry pull request 11909, read at its head
#   commit below (a single_version_override that names that registry for curl alone). curl
#   8.23.0's entry keys Microsoft's flags (/DBUILDING_LIBCURL, /DUSE_SCHANNEL, ...) on
#   @platforms//os:windows, so clang's GNU driver reads each as a missing file and GCC as a file
#   too; that request's entry writes them as -D, which every Windows compiler reads.
#
# mingw only (the llvm module's hermetic clang):
# - zlib 1.3.1.bcr.7, the oldest entry that keys its /wd warning flags on
#   @rules_cc//cc/compiler:msvc-cl. 1.3.1.bcr.6, which libzip 1.12.1 asks for, keys them on
#   @platforms//os:windows, and clang reads "/wd4127" as a file. netcdf-c compiles no zlib code
#   itself, so its entry takes no zlib floor: a user on this toolchain needs zlib 1.3.1.bcr.7 or
#   later in their graph.
# - libzip 1.12.1 with libzip-check-symbol-exists.patch. Upstream's CMakeLists.txt checks nine
#   names with check_symbol_exists() (declared by a header, as a macro or with an address that
#   links); the entry checks them with AC_CHECK_FUNC's bare link and no header. mingw-w64's UCRT
#   headers, which the llvm module builds against, define _snprintf_s, _snwprintf_s and
#   localtime_s only inline, with no library symbol, so the entry finds none of them, compat.h
#   then defines its own _snwprintf_s over the header's, and 125 of libzip's files fail to compile
#   (run 49717208534). The patch gives the nine checks CMake's own program; libzip_checks.sh
#   compares both with upstream's CMake checks on every toolchain. PROBE_LIBZIP=released in the
#   environment holds this one back (libzip_checks.sh's own tree, which adds it itself).
# - boringssl 0.20260616.0, which curl brings, with boringssl-mingw-clang-pthread.patch.
#   crypto/internal.h takes POSIX threads on every MinGW (OPENSSL_PTHREADS unless OPENSSL_WINDOWS
#   without __MINGW32__), but the entry's BUILD.bazel gives :crypto -pthread only off Windows, and
#   clang's GNU driver, unlike MSYS2's MinGW-w64 GCC, links no threads library unless asked: 357 of
#   each row's links failed on the same ten pthread_* symbols, all from thread_pthread.o (run
#   49747157042). The llvm module's CRT folder has libpthread.a (its winpthreads build). The patch
#   adds -lpthread for the compiler "clang" on Windows, in a second select() beside the entry's, so
#   that no other arm changes. A fix for BoringSSL's own BUILD.bazel; a transitive dependency of
#   netcdf-c's (through curl), so nothing of it goes into netcdf-c's entry.
#
# mingw-gcc only (Bazel's own MinGW-w64 GCC toolchain, MSYS2's GCC 15 and later):
# - m4 1.4.21.bcr.8 with m4-uses-msvcrt-check.patch (as on ci-probe/netcdf-c-4.10.1-mingw-gcc-m4-msvcrt,
#   whose runs 49702870119 and 49705696254 showed m4 linking and running under MinGW GCC on 7.4.0,
#   9.3.3 and 10.0.0rc4). The entry decides gnulib's USES_MSVCRT with a select() on the compiler,
#   0 for every compiler but msvc-cl and clang-cl; MSYS2's MINGW64 GCC runs on the old msvcrt, so
#   stdio-consolesafe.c is left out while stdio-write.c still calls it, and m4.exe fails to link.
#   The patch is the whole difference that rules_cc_autoconf's converter makes in m4's
#   autoconf.bzl with the fix on sallustfire/rules_cc_autoconf's fix/convert-msvcrt-build-time-check
#   (6dc0027d): a check compiled for the target in place of the select.
# - gnu++17 for every C++ compile, target and exec. Bazel's MinGW GCC toolchain compiles C++ as
#   gnu++14, and BoringSSL 0.20260616.0, which curl brings, needs C++17 (std::is_const_v in
#   openssl/span.h). gnu++, not c++, keeps the GNU extensions that the toolchain's own flag keeps.
#   BoringSSL 0.20260616.0.bcr.1 asks for C++17 itself.
# - HAVE_STDBOOL_H and HAVE_BOOL_T for curl's own sources, target and exec. curl's
#   lib/config-win32.h defines them only under _MSC_VER >= 1800, so under GCC curl_setup.h
#   declares "typedef enum { ... } bool;", which C23, the default dialect from GCC 15 (the fork's
#   runner has MSYS2's GCC 16.2.0), refuses: bool is a keyword there. The request keeps that header.
#   MinGW-w64 GCC has stdbool.h and bool, so both defines are true there.
# - libxml2 2.15.4 with libxml2-mingw-gcc-linkopts.patch. The entry's linkopts select() has arms
#   for the compilers clang-cl, msvc-cl and clang on Windows, so MinGW GCC (compiler "mingw-gcc")
#   falls to the default, -lm -pthread -ldl, and every program that links libxml2 fails with
#   "cannot find -ldl": MinGW-w64 has no libdl (fork run 49717208534). The patch adds a mingw-gcc
#   arm with -lbcrypt, what upstream's CMake links on Windows and the entry's clang arm has, as
#   libzip 1.12.1's entry already has a windows_mingw_gcc setting. Every other arm is unchanged.
#
# Reads W (the probe's work folder) from the environment.
set -eu
[ $# = 2 ] || { echo "usage: mingw_deps.sh KIND DIR"; exit 2; }
KIND=$1; D=$2
case "$KIND" in mingw|mingw-gcc) ;; *) exit 0 ;; esac
M="$D/MODULE.bazel"
[ -f "$M" ] || { echo "::error::mingw_deps.sh: no MODULE.bazel in $D"; exit 2; }
# bazelbuild/bazel-central-registry pull request 11909's head (15 December 2026), by commit.
CURL_REGISTRY=https://raw.githubusercontent.com/bazelbuild/bazel-central-registry/5d174b71ed621413acfb20c31eeb21ab88f67944
{
  echo
  echo "# Added by the CI probe (mingw_deps.sh): curl from registry pull request 11909."
  echo "single_version_override("
  echo "    module_name = \"curl\","
  echo "    registry = \"$CURL_REGISTRY\","
  echo "    version = \"8.23.0.bcr.1\","
  echo ")"
  if [ "$KIND" = mingw ]; then
    echo
    echo "# Added by the CI probe (mingw_deps.sh): zlib's first entry that keys /wd flags on the compiler."
    echo "single_version_override("
    echo "    module_name = \"zlib\","
    echo "    version = \"1.3.1.bcr.7\","
    echo ")"
    if [ "${PROBE_LIBZIP:-}" != released ]; then
      echo
      echo "# Added by the CI probe (mingw_deps.sh): libzip's checks as upstream's CMake writes them."
      echo "single_version_override("
      echo "    module_name = \"libzip\","
      echo "    patch_strip = 1,"
      echo "    patches = [\"//probe_deps:libzip-check-symbol-exists.patch\"],"
      echo "    version = \"1.12.1\","
      echo ")"
    fi
    echo
    echo "# Added by the CI probe (mingw_deps.sh): BoringSSL's threads library under clang's MinGW driver."
    echo "single_version_override("
    echo "    module_name = \"boringssl\","
    echo "    patch_strip = 1,"
    echo "    patches = [\"//probe_deps:boringssl-mingw-clang-pthread.patch\"],"
    echo "    version = \"0.20260616.0\","
    echo ")"
  fi
  if [ "$KIND" = mingw-gcc ]; then
    echo
    echo "# Added by the CI probe (mingw_deps.sh): m4's USES_MSVCRT from a check compiled for the target."
    echo "single_version_override("
    echo "    module_name = \"m4\","
    echo "    patch_strip = 1,"
    echo "    patches = [\"//probe_deps:m4-uses-msvcrt-check.patch\"],"
    echo "    version = \"1.4.21.bcr.8\","
    echo ")"
    echo
    echo "# Added by the CI probe (mingw_deps.sh): libxml2's link flags for MinGW GCC, without -ldl."
    echo "single_version_override("
    echo "    module_name = \"libxml2\","
    echo "    patch_strip = 1,"
    echo "    patches = [\"//probe_deps:libxml2-mingw-gcc-linkopts.patch\"],"
    echo "    version = \"2.15.4\","
    echo ")"
  fi
} >> "$M"
if [ "$KIND" = mingw ]; then
  mkdir -p "$D/probe_deps"
  cp "$W/probe/boringssl-mingw-clang-pthread.patch" "$D/probe_deps/"
  if [ "${PROBE_LIBZIP:-}" != released ]; then
    cp "$W/probe/libzip-check-symbol-exists.patch" "$D/probe_deps/"
  fi
  echo '# Added by the CI probe: the patches mingw_deps.sh applies to boringssl 0.20260616.0 and libzip 1.12.1.' > "$D/probe_deps/BUILD.bazel"
fi
if [ "$KIND" = mingw-gcc ]; then
  mkdir -p "$D/probe_deps"
  cp "$W/probe/m4-uses-msvcrt-check.patch" "$W/probe/libxml2-mingw-gcc-linkopts.patch" "$D/probe_deps/"
  echo '# Added by the CI probe: the patches mingw_deps.sh applies to m4 1.4.21.bcr.8 and libxml2 2.15.4.' > "$D/probe_deps/BUILD.bazel"
  {
    echo
    echo "# Added by the CI probe (mingw_deps.sh): C++17 for BoringSSL, and curl's bool under C23."
    echo "build --cxxopt=-std=gnu++17 --host_cxxopt=-std=gnu++17"
    echo "build --per_file_copt=external/curl[+~]/.*@-DHAVE_STDBOOL_H=1,-DHAVE_BOOL_T=1"
    echo "build --host_per_file_copt=external/curl[+~]/.*@-DHAVE_STDBOOL_H=1,-DHAVE_BOOL_T=1"
  } >> "$D/.bazelrc"
fi
echo "mingw_deps.sh: $KIND: $D"
