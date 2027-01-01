#!/bin/bash
# mingw_gcc.sh install
# mingw_gcc.sh wire DIR
#
# The MinGW GCC rows' toolchain: Bazel's own MinGW-w64 GCC toolchain, cc-toolchain-x64_windows_mingw
# (compiler "mingw-gcc"), which Bazel defines beside its default cl.exe one and does not register.
# Its tools are MSYS2's mingw64 GCC, found from BAZEL_SH (<MSYS2 root>/mingw64/bin/gcc), and its
# toolchain() asks for an execution platform with a "mingw" compiler constraint. Bazel 9 and later
# take the toolchain from rules_cc (its cc_configure_extension, local_config_cc), with rules_cc's
# //cc/private/toolchain:mingw constraint; Bazel 7 and 8 have it in bazel_tools.
#
# install: GitHub's Windows image has MSYS2 at C:\msys64 without its mingw64 GCC (the image's own
# GCC in C:\mingw64 is another build, which Bazel's toolchain doesn't look for). This installs
# mingw-w64-x86_64-gcc with pacman, which checks each package's signature, records the versions,
# and compiles and links one program with C:\msys64\mingw64\bin first on PATH: gcc.exe starts
# helpers that load DLLs only that folder holds, so a GCC that can't start them fails here, by name.
# Needs BAZEL_SH to be MSYS2's bash, C:\msys64\usr\bin\bash.exe.
#
# wire DIR: give the root module in DIR the toolchain. MODULE.bazel gets the cc_configure extension
# for the toolchain's repository, and a bazel_dep on platforms (and on rules_cc, Bazel 9 and later)
# where it has none, at PLATFORMS_VERSION and RULES_CC_VERSION from the environment, versions the
# graph resolves anyway or lifts past. DIR/probe_platform/BUILD.bazel gets a platform with x86_64,
# windows and the mingw constraint; DIR/.bazelrc gets the toolchain, that platform as the target
# and first execution platform, and -static on every link, target and exec, so that a C++ program
# imports no libstdc++ or winpthread DLL that Windows would look for on PATH (the image's own GCC
# folder is on PATH too). Reads USE_BAZEL_VERSION.
set -euo pipefail
cmd="${1:-}"
case "$cmd" in
  install)
    [ $# = 1 ] || { echo "usage: mingw_gcc.sh install"; exit 2; }
    SH="${BAZEL_SH:-}"
    case "$(printf '%s' "$SH" | tr 'A-Z\\' 'a-z/')" in
      c:/msys64/usr/bin/bash.exe) ;;
      *) echo "::error::BAZEL_SH is '$SH', not MSYS2's C:\\msys64\\usr\\bin\\bash.exe"; exit 1 ;;
    esac
    MSYS=/c/msys64/usr/bin/bash.exe
    [ -x "$MSYS" ] || { echo "::error::no MSYS2 bash at $MSYS"; exit 1; }
    ok=0
    for i in 1 2 3; do
      if env CHERE_INVOKING=1 MSYSTEM=MSYS "$MSYS" -lc 'pacman -Sy --noconfirm --needed --noprogressbar mingw-w64-x86_64-gcc'; then ok=1; break; fi
      echo "pacman failed (try $i of 3)"; sleep 20
    done
    [ "$ok" = 1 ] || { echo "::error::pacman could not install mingw-w64-x86_64-gcc"; exit 1; }
    G=/c/msys64/mingw64/bin/gcc.exe
    [ -x "$G" ] || { echo "::error::no gcc at $G after the install"; exit 1; }
    for t in g++ ar as ld nm objcopy strip; do
      [ -x "/c/msys64/mingw64/bin/$t.exe" ] || { echo "::error::no $t.exe in C:\\msys64\\mingw64\\bin"; exit 1; }
    done
    S="$(cygpath -m "${RUNNER_TEMP:?}")/mingw-gcc-smoke"
    mkdir -p "$S"
    printf 'int main(void) { return 0; }\n' > "$S/smoke.c"
    PATH="/c/msys64/mingw64/bin:$PATH" "$G" -o "$S/smoke.exe" "$S/smoke.c" \
      || { echo "::error::MSYS2's GCC could not compile and link a test program"; exit 1; }
    V="$("$G" --version | tr -d '\r' | sed -n 1p)"
    M="$("$G" -dumpmachine | tr -d '\r')"
    T="$("$G" -v 2>&1 | tr -d '\r' | sed -n 's/^Thread model: //p')"
    P="$(env CHERE_INVOKING=1 MSYSTEM=MSYS "$MSYS" -lc 'pacman -Q mingw-w64-x86_64-gcc mingw-w64-x86_64-binutils mingw-w64-x86_64-crt mingw-w64-x86_64-headers mingw-w64-x86_64-winpthreads 2>/dev/null || pacman -Q mingw-w64-x86_64-gcc mingw-w64-x86_64-binutils' | tr -d '\r' | tr '\n' ' ')"
    echo "MinGW-w64 GCC: $V; $M; thread model $T"
    echo "packages: $P"
    [ "$M" = x86_64-w64-mingw32 ] || { echo "::error::gcc targets $M, not x86_64-w64-mingw32"; exit 1; }
    { echo "- MinGW-w64 GCC (MSYS2 mingw64): $V; $M; thread model $T"; echo "- Packages: $P"; } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    ;;
  wire)
    [ $# = 2 ] || { echo "usage: mingw_gcc.sh wire DIR"; exit 2; }
    D="$2"
    M="$D/MODULE.bazel"
    [ -f "$M" ] || { echo "::error::mingw_gcc.sh: no MODULE.bazel in $D"; exit 2; }
    BV="${USE_BAZEL_VERSION:?USE_BAZEL_VERSION is not set}"
    if [ "${BV%%.*}" -ge 9 ]; then
      EXT='@rules_cc//cc:extensions.bzl'; REPO=rules_cc_local_config_cc
      MINGW='@rules_cc//cc/private/toolchain:mingw'; FROM="rules_cc"
    else
      EXT='@bazel_tools//tools/cpp:cc_configure.bzl'; REPO=bazel_tools_local_config_cc
      MINGW='@bazel_tools//tools/cpp:mingw'; FROM="bazel_tools"
    fi
    {
      echo
      echo "# Added by the CI probe: Bazel's own MinGW-w64 GCC toolchain, from $FROM."
      echo "probe_cc_configure = use_extension(\"$EXT\", \"cc_configure_extension\")"
      echo "use_repo(probe_cc_configure, $REPO = \"local_config_cc\")"
    } >> "$M"
    DEPS=()
    if ! tr -d '\r\n' < "$M" | grep -qE 'bazel_dep\([^)]*name *= *"platforms"'; then
      DEPS+=("bazel_dep(name = \"platforms\", version = \"${PLATFORMS_VERSION:?PLATFORMS_VERSION is not set}\")")
    fi
    if [ "$FROM" = rules_cc ] && ! tr -d '\r\n' < "$M" | grep -qE 'bazel_dep\([^)]*name *= *"rules_cc"'; then
      DEPS+=("bazel_dep(name = \"rules_cc\", version = \"${RULES_CC_VERSION:?RULES_CC_VERSION is not set}\")")
    fi
    [ "${#DEPS[@]}" = 0 ] || { echo; printf '%s\n' "${DEPS[@]}"; } >> "$M"
    mkdir -p "$D/probe_platform"
    {
      echo "# Added by the CI probe: the platform that selects Bazel's MinGW-w64 GCC toolchain."
      echo "platform("
      echo "    name = \"x64_windows-mingw-gcc\","
      echo "    constraint_values = ["
      echo "        \"@platforms//cpu:x86_64\","
      echo "        \"@platforms//os:windows\","
      echo "        \"$MINGW\","
      echo "    ],"
      echo ")"
    } > "$D/probe_platform/BUILD.bazel"
    {
      echo
      echo "# Added by the CI probe: Bazel's own MinGW-w64 GCC toolchain."
      echo "common --extra_toolchains=@$REPO//:cc-toolchain-x64_windows_mingw"
      echo "common --extra_execution_platforms=//probe_platform:x64_windows-mingw-gcc"
      echo "common --platforms=//probe_platform:x64_windows-mingw-gcc"
      echo "build --linkopt=-static --host_linkopt=-static"
    } >> "$D/.bazelrc"
    echo "mingw_gcc.sh: wired $D ($FROM)"
    ;;
  *) echo "usage: mingw_gcc.sh install | wire DIR"; exit 2 ;;
esac
