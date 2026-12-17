#!/bin/bash
# toolchain.sh KIND MODULE DIR: give the root module in DIR (a fresh consumer, or a test module that
# reads the module's own tree through local_path_override) the row's toolchain and the probe's
# settings, appended to DIR/MODULE.bazel and DIR/.bazelrc.
#
# Every kind: the registry is this run's own commit (PIN_REGISTRY), which is the registry's main at
# the base commit plus the three drafted versions, and nothing else; no lockfile.
#
# KIND:
# - msvc, gnu, apple: Bazel's own C toolchain for the machine (cl.exe on Windows, the system GCC on
#   Linux, Apple clang on macOS). Nothing more: the registry's CI runs these the same way.
# - mingw: the llvm module's hermetic clang and lld for x86_64-w64-windows-gnu
#   (llvm_mingw_toolchain.bazel), with Bazel's host C++ toolchain detection off and the llvm
#   module's Windows platform as target and execution platform.
# - mingw-gcc: Bazel's own MinGW-w64 GCC toolchain (MSYS2's GCC), wired by mingw_gcc.sh.
#
# What a MinGW user of these modules needs from elsewhere in the graph, added to the root as a
# plain bazel_dep (which only raises a version, as any root module may), and printed:
# - MODULE libzip, mingw and mingw-gcc: boringssl 0.20260616.0.bcr.1, the drafted version, in place
#   of the 0.20250514.0 that libzip's own MODULE.bazel names, which has neither MinGW fix. libzip's
#   enable_openssl=False variant builds no BoringSSL at all.
# - MODULE libzip, mingw: zlib 1.3.1.bcr.7, the first zlib entry that gives Microsoft's /wd warning
#   flags to Microsoft's compiler only. libzip names 1.3.1.bcr.6, which gives them to every
#   compiler on Windows, and clang's GNU driver reads "/wd4127" as a file name.
# - MODULE libzip, mingw-gcc: "--action_env=PATH", with C:\msys64\mingw64\bin first on PATH (the
#   workflow puts it there). rules_cc_autoconf, which runs libzip's configure checks, gives each
#   check the default action environment over the toolchain's, so MSYS2's gcc.exe loses the PATH
#   that Bazel's MinGW toolchain sets for its own compiles, can't start its helpers, and every
#   check quietly answers "no". This is rules_cc_autoconf's fault, not libzip's.
#   PROBE_ACTION_PATH=full in the environment gives, in place of that, a whole PATH on both
#   --action_env and --host_action_env: MSYS2's mingw64 folder, MSYS2's own folders and Windows'
#   (FULL_PATH below), so that no other GCC's folder from the client's PATH can come first or
#   between, and the checks' environment is the same on every Bazel release.
# - MODULE libzip, any kind, with PROBE_AUTOCONF=VERSION in the environment: rules_cc_autoconf
#   lifted to VERSION by a root bazel_dep (unless the root names it already), to sweep the releases
#   from libzip's floor up. It stays under PROBE_NO_LIFTS: it is the row's subject, not something a
#   MinGW user needs.
# The bazel_deps added are listed, one MODULE@VERSION a line, in DIR/probe_lifts.txt, and row.sh
# fails a row whose graph does not resolve each to that exact version.
# PROBE_NO_LIFTS=1 in the environment leaves out the two bazel_deps (not the PATH), for the step
# that shows what libzip's own graph does under MinGW.
#
# Reads W (the probe's work folder; W/probe holds this file's neighbours) and PIN_REGISTRY, and for
# mingw-gcc USE_BAZEL_VERSION, PLATFORMS_VERSION and RULES_CC_VERSION, from the environment.
set -eu
[ $# = 3 ] || { echo "usage: toolchain.sh KIND MODULE DIR"; exit 2; }
KIND=$1; MOD=$2; D=$3
case "$KIND" in msvc|gnu|apple|mingw|mingw-gcc) ;; *) echo "::error::toolchain.sh: unknown kind $KIND"; exit 2 ;; esac
M="$D/MODULE.bazel"
[ -f "$M" ] || { echo "::error::toolchain.sh: no MODULE.bazel in $D"; exit 2; }
if [ "$KIND" = mingw ]; then
  { echo; cat "$W/probe/llvm_mingw_toolchain.bazel"; } >> "$M"
fi
{
  echo
  echo "# Added by the CI probe."
  echo "common --registry=${PIN_REGISTRY:?PIN_REGISTRY is not set}"
  echo "common --lockfile_mode=off"
  echo "build --verbose_failures"
  if [ "$KIND" = mingw ]; then
    echo "common --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1"
    echo "common --platforms=@llvm//platforms:windows_x86_64"
    echo "common --extra_execution_platforms=@llvm//platforms:windows_x86_64"
  fi
} >> "$D/.bazelrc"
if [ "$KIND" = mingw-gcc ]; then
  bash "$W/probe/mingw_gcc.sh" wire "$D"
fi
if [ "$MOD" = libzip ] && [ "${PROBE_NO_LIFTS:-}" != 1 ] && { [ "$KIND" = mingw ] || [ "$KIND" = mingw-gcc ]; }; then
  echo "boringssl@0.20260616.0.bcr.1" > "$D/probe_lifts.txt"
  [ "$KIND" != mingw ] || echo "zlib@1.3.1.bcr.7" >> "$D/probe_lifts.txt"
  {
    echo
    echo "# Added by the CI probe (toolchain.sh): what a MinGW user of libzip needs elsewhere in the graph."
    echo "bazel_dep(name = \"boringssl\", version = \"0.20260616.0.bcr.1\")"
    if [ "$KIND" = mingw ]; then
      echo "bazel_dep(name = \"zlib\", version = \"1.3.1.bcr.7\")"
    fi
  } >> "$M"
fi
FULL_PATH='C:/msys64/mingw64/bin;C:/msys64/usr/bin;C:/msys64/bin;C:/Windows;C:/Windows/System32;C:/Windows/System32/WindowsPowerShell/v1.0'
if [ "$MOD" = libzip ] && [ "$KIND" = mingw-gcc ]; then
  case "${PROBE_ACTION_PATH:-bare}" in
    bare)
      {
        echo
        echo "# Added by the CI probe (toolchain.sh): rules_cc_autoconf's checks need MSYS2's mingw64 folder on PATH."
        echo "common --action_env=PATH"
      } >> "$D/.bazelrc"
      ;;
    full)
      {
        echo
        echo "# Added by the CI probe (toolchain.sh): rules_cc_autoconf's checks get this whole PATH, MSYS2's mingw64 folder first."
        echo "common --action_env=PATH=$FULL_PATH"
        echo "common --host_action_env=PATH=$FULL_PATH"
      } >> "$D/.bazelrc"
      ;;
    *) echo "::error::toolchain.sh: PROBE_ACTION_PATH is '$PROBE_ACTION_PATH', not bare or full"; exit 2 ;;
  esac
fi
if [ "$MOD" = libzip ] && [ -n "${PROBE_AUTOCONF:-}" ] && [ "${PROBE_AUTOCONF:-}" != - ]; then
  [[ "$PROBE_AUTOCONF" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "::error::toolchain.sh: PROBE_AUTOCONF '$PROBE_AUTOCONF'"; exit 2; }
  if ! tr -d '\r\n' < "$M" | grep -qE 'bazel_dep\([^)]*name *= *"rules_cc_autoconf"'; then
    {
      echo
      echo "# Added by the CI probe (toolchain.sh): rules_cc_autoconf at the release this row sweeps."
      echo "bazel_dep(name = \"rules_cc_autoconf\", version = \"$PROBE_AUTOCONF\")"
    } >> "$M"
  fi
  echo "rules_cc_autoconf@$PROBE_AUTOCONF" >> "$D/probe_lifts.txt"
fi
echo "toolchain.sh: $KIND, $MOD: $D"
