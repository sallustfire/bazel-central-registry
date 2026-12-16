#!/bin/bash
# mingw_gcc.sh install
# mingw_gcc.sh wire DIR PLATFORMS_VERSION
#
# The floor row's MinGW-w64 toolchain: Bazel's own, not the llvm module's. Bazel 7's bazel_tools
# defines a MinGW-w64 GCC toolchain, @local_config_cc//:cc-toolchain-x64_windows_mingw (compiler
# "mingw-gcc"), beside its default cl.exe one. It is not registered by default. Its tools are
# MSYS2's mingw64 GCC, found from BAZEL_SH: <MSYS2 root>/mingw64/bin/gcc. Its toolchain() asks for
# an execution platform with bazel_tools' own "mingw" compiler constraint. Bazel's own Windows tests
# wire it this way (bazel_windows_cpp_test.py, testCompilerSettingMingwGcc, in 7.2.1 and 7.4.0).
#
# install: GitHub's Windows image has MSYS2 at C:\msys64 with no mingw64 packages (its GCC is a
# separate build in C:\mingw64, which Bazel's toolchain does not look for). So this installs MSYS2's
# own mingw-w64-x86_64-gcc with pacman, which checks each package's signature, and records the
# versions it got. It needs BAZEL_SH to be MSYS2's bash, C:\msys64\usr\bin\bash.exe. Then it compiles
# and links one program with C:\msys64\mingw64\bin first on PATH. MSYS2's gcc.exe starts helpers that
# sit in other folders (cc1.exe and collect2.exe under lib/gcc, as.exe and ld.exe under
# x86_64-w64-mingw32/bin) and import DLLs only C:\msys64\mingw64\bin holds (gmp, mpfr, mpc, isl, zlib,
# zstd, libintl, winpthread). Windows looks for a DLL beside the program, in its own folders, then on
# PATH, so GCC compiles only with that folder on PATH. Bazel's toolchain sets PATH to it for its own
# compiles and links (the gcc_env feature), and wire's rules_cc_autoconf patch (below) passes that
# on to rules_cc_autoconf's checks. A GCC that can't start its helpers fails here, by name, not later
# as a wrong answer.
#
# wire DIR PLATFORMS_VERSION: give the Bazel tree in DIR (one that will be a root module) the
# toolchain. Its MODULE.bazel gets bazel_tools' cc_configure extension, for the toolchain's
# repository under the name bazel_tools_local_config_cc (bazel_tools', never rules_cc's: rules_cc
# 0.2.x on Bazel 7.4.0 has its own copy, whose toolchain asks for rules_cc's constraint instead), and,
# if it has none, a bazel_dep on platforms at PLATFORMS_VERSION, which the caller gives as the
# version this Bazel resolves anyway, so the graph does not move. DIR/probe_platform/BUILD.bazel gets
# the platform x86_64, windows and bazel_tools' mingw; DIR/.bazelrc gets the toolchain first and that
# platform as the target and the first execution platform, and -static on every link, target and
# exec. Without it, Bazel's toolchain (which adds -lstdc++ to each link) leaves C++ programs
# importing libstdc++-6.dll, which Windows then looks for on PATH, where another GCC's folder may
# come first (the image's own GCC, C:\mingw64\bin, a UCRT build, is on PATH); with it, programs
# import only system DLLs, as the hermetic toolchain's do (its C++ runtime is linked in too). Nothing
# else changes: host C++ detection stays on, as Bazel's toolchain is one of its products.
#
# Bazel 9 and later (the netcdf-c probe's addition, read from USE_BAZEL_VERSION): bazel_tools no
# longer has the cc_configure extension or the toolchain. Its tools/cpp/cc_configure.bzl only
# forwards cc_configure to rules_cc, and its "mingw" is an alias of rules_cc's
# //cc/private/toolchain:mingw (read in Bazel 9.3.3's and 10.0.0rc4's embedded bazel_tools). The
# same toolchain, cc-toolchain-x64_windows_mingw, is in rules_cc's own local_config_cc
# (cc/private/toolchain/BUILD.windows.tpl in rules_cc 0.2.17, the release 9.3.3 resolves), and asks
# for rules_cc's mingw constraint on its execution platform. So there the tree gets rules_cc's
# cc_configure_extension as rules_cc_local_config_cc, and the platform takes rules_cc's constraint;
# and, if the tree has no bazel_dep on rules_cc, one at RULES_CC_VERSION (from the environment; the
# caller gives the module's own floor, which the graph lifts anyway). On Bazel 7 and 8 nothing
# changes from the HDF5 probe's wiring above.
#
# rules_cc_autoconf's checks (the netcdf-c probe's addition): wire also gives the tree a
# single_version_override of rules_cc_autoconf with rules_cc_autoconf-check-env.patch, so that each
# CcAutoconfCheck action gets the toolchain's environment over Bazel's default one, as the
# toolchain's own compiles and links do. Unpatched, rules_cc_autoconf 0.35.0 to 0.39.0 (and its
# main) run a check with env = toolchain env | default shell env, so the default shell env's PATH
# replaces the toolchain's PATH=c:/msys64/mingw64/bin (rules_cc's gcc_env feature). MSYS2's gcc.exe
# then starts cc1.exe, which can't load its DLLs, and every probe fails: a header, type or function
# check quietly answers "no", and a computed value can't be evaluated. Bazel 9 and later default to
# --incompatible_strict_action_env, whose PATH is only MSYS2's bin folders and Windows' own, so every
# MinGW GCC user there gets this; on Bazel 7 and 8 the default PATH ends in the Bazel client's
# PATH, so it shows only when C:\msys64\mingw64\bin is not on it. The same patch is the commit on
# sallustfire/rules_cc_autoconf's fix/check-env-toolchain-path for upstream, rebased from 0.39.0
# onto 0.35.0, the release netcdf-c's graph resolves; it applies to whichever release the graph
# resolves, or Bazel stops on it.
set -euo pipefail
cmd="${1:-}"
case "$cmd" in
  install)
    [ $# = 1 ] || { echo "usage: mingw_gcc.sh install"; exit 2; }
    SH="${BAZEL_SH:-}"
    case "$(printf '%s' "$SH" | tr 'A-Z\\' 'a-z/')" in
      c:/msys64/usr/bin/bash.exe) ;;
      *) echo "::error::BAZEL_SH is '$SH', not MSYS2's C:\\msys64\\usr\\bin\\bash.exe: Bazel would look for MinGW-w64 GCC elsewhere"; exit 1 ;;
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
      || { echo "::error::MSYS2's GCC could not compile and link a test program with C:\\msys64\\mingw64\\bin first on PATH"; exit 1; }
    echo "MSYS2's GCC compiled and linked a test program with C:\\msys64\\mingw64\\bin first on PATH"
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
    [ $# = 3 ] || { echo "usage: mingw_gcc.sh wire DIR PLATFORMS_VERSION"; exit 2; }
    D="$2"; PV="$3"
    M="$D/MODULE.bazel"
    [ -f "$M" ] || { echo "::error::mingw_gcc.sh: no MODULE.bazel in $D"; exit 2; }
    [[ "$PV" =~ ^[0-9][0-9.]*$ ]] || { echo "::error::mingw_gcc.sh: platforms version '$PV'"; exit 2; }
    BV="${USE_BAZEL_VERSION:?USE_BAZEL_VERSION is not set}"
    if [ "${BV%%.*}" -ge 9 ]; then
      EXT='@rules_cc//cc:extensions.bzl'; REPO=rules_cc_local_config_cc
      MINGW='@rules_cc//cc/private/toolchain:mingw'; FROM="rules_cc (Bazel $BV)"
    else
      EXT='@bazel_tools//tools/cpp:cc_configure.bzl'; REPO=bazel_tools_local_config_cc
      MINGW='@bazel_tools//tools/cpp:mingw'; FROM="bazel_tools (Bazel $BV)"
    fi
    {
      echo
      echo "# Added by the CI probe: Bazel's own MinGW-w64 GCC toolchain, from $FROM."
      echo "probe_cc_configure = use_extension(\"$EXT\", \"cc_configure_extension\")"
      echo "use_repo(probe_cc_configure, $REPO = \"local_config_cc\")"
      if ! tr -d '\r\n' < "$M" | grep -qE 'bazel_dep\([^)]*name *= *"platforms"'; then
        echo "bazel_dep(name = \"platforms\", version = \"$PV\")"
      fi
      if [ "$REPO" = rules_cc_local_config_cc ] && ! tr -d '\r\n' < "$M" | grep -qE 'bazel_dep\([^)]*name *= *"rules_cc"'; then
        echo "bazel_dep(name = \"rules_cc\", version = \"${RULES_CC_VERSION:?RULES_CC_VERSION is not set}\")"
      fi
      echo
      echo "# Added by the CI probe: rules_cc_autoconf's checks get the toolchain's environment"
      echo "# (rules_cc_autoconf-check-env.patch; see mingw_gcc.sh)."
      echo "single_version_override("
      echo "    module_name = \"rules_cc_autoconf\","
      echo "    patch_strip = 1,"
      echo "    patches = [\"//probe_platform:rules_cc_autoconf-check-env.patch\"],"
      echo ")"
    } >> "$M"
    mkdir -p "$D/probe_platform"
    cp "$(dirname "$0")/rules_cc_autoconf-check-env.patch" "$D/probe_platform/"
    {
      echo "# Added by the CI probe: the platform that selects Bazel's MinGW-w64 GCC toolchain, which asks for"
      echo "# the \"mingw\" constraint of $FROM on its execution platform."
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
    echo "mingw_gcc.sh: wired $D"
    ;;
  *) echo "usage: mingw_gcc.sh install | wire DIR PLATFORMS_VERSION"; exit 2 ;;
esac
