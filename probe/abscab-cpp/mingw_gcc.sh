#!/bin/bash
# mingw_gcc.sh install
# mingw_gcc.sh wire DIR PLATFORMS_VERSION
#
# MinGW-w64 on the floor Bazel. The registry's hermetic llvm module needs Bazel 7.7 or later (and
# repository_ctx.repo_metadata, which no Bazel 7 has), so the floor row uses the MinGW-w64 GCC
# toolchain that Bazel 7's own bazel_tools defines beside cl.exe, compiler "mingw-gcc", target
# @bazel_tools_local_config_cc//:cc-toolchain-x64_windows_mingw. It is not registered by default
# and takes its tools from <MSYS2 root>/mingw64/bin, found through BAZEL_SH.
#
# install: GitHub's Windows image has MSYS2 at C:\msys64 but none of its mingw64 packages, so this
# installs mingw-w64-x86_64-gcc with pacman (which checks each package's signature) and records the
# versions. BAZEL_SH must be MSYS2's bash.
#
# wire DIR PLATFORMS_VERSION: give the root module in DIR that toolchain: bazel_tools' cc_configure
# extension for the toolchain's repository; a bazel_dep on platforms at PLATFORMS_VERSION when the
# module has none (the caller passes the version the graph resolves anyway, so nothing moves); a
# platform with bazel_tools' "mingw" constraint, as target and first execution platform; and
# -static on every link, so C++ programs carry their runtime instead of finding libstdc++-6.dll on
# PATH, where the image's other GCC comes first.
set -euo pipefail
case "${1:-}" in
  install)
    [ $# = 1 ] || { echo "usage: mingw_gcc.sh install"; exit 2; }
    case "$(printf '%s' "${BAZEL_SH:-}" | tr 'A-Z\\' 'a-z/')" in
      c:/msys64/usr/bin/bash.exe) ;;
      *) echo "::error::BAZEL_SH is '${BAZEL_SH:-}', not C:\\msys64\\usr\\bin\\bash.exe"; exit 1 ;;
    esac
    MSYS=/c/msys64/usr/bin/bash.exe
    [ -x "$MSYS" ] || { echo "::error::no MSYS2 bash at $MSYS"; exit 1; }
    ok=0
    for i in 1 2 3; do
      if env CHERE_INVOKING=1 MSYSTEM=MSYS "$MSYS" -lc 'pacman -Sy --noconfirm --needed --noprogressbar mingw-w64-x86_64-gcc'; then ok=1; break; fi
      echo "pacman failed (try $i of 3)"; sleep 20
    done
    [ "$ok" = 1 ] || { echo "::error::pacman could not install mingw-w64-x86_64-gcc"; exit 1; }
    for t in gcc g++ ar as ld nm objcopy strip; do
      [ -x "/c/msys64/mingw64/bin/$t.exe" ] || { echo "::error::no $t.exe in C:\\msys64\\mingw64\\bin"; exit 1; }
    done
    G=/c/msys64/mingw64/bin/gcc.exe
    V="$("$G" --version | tr -d '\r' | sed -n 1p)"
    M="$("$G" -dumpmachine | tr -d '\r')"
    P="$(env CHERE_INVOKING=1 MSYSTEM=MSYS "$MSYS" -lc 'pacman -Q mingw-w64-x86_64-gcc mingw-w64-x86_64-gcc-libs mingw-w64-x86_64-binutils mingw-w64-x86_64-crt mingw-w64-x86_64-headers' 2>/dev/null | tr -d '\r' | tr '\n' ' ' || true)"
    echo "MinGW-w64 GCC: $V; $M"
    echo "packages: $P"
    # pacman's signature check can leave gpg-agent or dirmngr holding the step's output open.
    taskkill /F /IM gpg-agent.exe /IM dirmngr.exe > /dev/null 2>&1 || true
    [ "$M" = x86_64-w64-mingw32 ] || { echo "::error::gcc targets $M, not x86_64-w64-mingw32"; exit 1; }
    { echo "- MinGW-w64 GCC (MSYS2 mingw64): $V; $M"; echo "- Packages: $P"; } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
    ;;
  wire)
    [ $# = 3 ] || { echo "usage: mingw_gcc.sh wire DIR PLATFORMS_VERSION"; exit 2; }
    D="$2"; PV="$3"; M="$D/MODULE.bazel"
    [ -f "$M" ] || { echo "::error::mingw_gcc.sh: no MODULE.bazel in $D"; exit 2; }
    [[ "$PV" =~ ^[0-9][0-9.]*$ ]] || { echo "::error::mingw_gcc.sh: platforms version '$PV'"; exit 2; }
    {
      echo
      echo "# Added by the CI probe: Bazel's own MinGW-w64 GCC toolchain, from bazel_tools."
      echo 'probe_cc_configure = use_extension("@bazel_tools//tools/cpp:cc_configure.bzl", "cc_configure_extension")'
      echo 'use_repo(probe_cc_configure, bazel_tools_local_config_cc = "local_config_cc")'
      if ! tr -d '\r\n' < "$M" | grep -qE 'bazel_dep\([^)]*name *= *"platforms"'; then
        echo "bazel_dep(name = \"platforms\", version = \"$PV\")"
      fi
    } >> "$M"
    mkdir -p "$D/probe_platform"
    cat > "$D/probe_platform/BUILD.bazel" <<'B'
# Added by the CI probe: the platform that selects Bazel's own MinGW-w64 GCC toolchain.
platform(
    name = "x64_windows-mingw-gcc",
    constraint_values = [
        "@platforms//cpu:x86_64",
        "@platforms//os:windows",
        "@bazel_tools//tools/cpp:mingw",
    ],
)
B
    {
      echo
      echo "# Added by the CI probe: Bazel's own MinGW-w64 GCC toolchain."
      echo "common --extra_toolchains=@bazel_tools_local_config_cc//:cc-toolchain-x64_windows_mingw"
      echo "common --extra_execution_platforms=//probe_platform:x64_windows-mingw-gcc"
      echo "common --platforms=//probe_platform:x64_windows-mingw-gcc"
      echo "build --linkopt=-static --host_linkopt=-static"
    } >> "$D/.bazelrc"
    echo "mingw_gcc.sh: wired $D"
    ;;
  *) echo "usage: mingw_gcc.sh install | wire DIR PLATFORMS_VERSION"; exit 2 ;;
esac
