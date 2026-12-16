#!/bin/bash
# m4_msvcrt.sh KIND VARIANT OUT: build m4 1.4.21.bcr.8 (@m4//:m4, the build tool netcdf-c's libsrc
# needs) in a fresh consumer with the row's toolchain, as netcdf-c's graph has it (rules_cc_autoconf
# 0.35.0), and record what decided gnulib's USES_MSVCRT, whether m4 links, and whether it runs.
#
# Why: gnulib-comp.m4 sets USES_MSVCRT to 1 on a mingw* or windows* host when its AC_EGREP_CPP
# program, which has no #include, finds _UCRT undefined: the old msvcrt. GL_COND_OBJ_STDIO_CONSOLESAFE
# then compiles lib/stdio-consolesafe.c, which defines gl_consolesafe_fwrite and, for MinGW,
# gl_consolesafe_vfprintf. lib/stdio-write.c calls them under the same test, made after <stdio.h>.
# m4 1.4.21.bcr.8 sets USES_MSVCRT with a select() on the compiler instead (1 for msvc-cl and
# clang-cl, 0 for every other compiler), from rules_cc_autoconf's converter. MSYS2's MINGW64 GCC
# runs on the old msvcrt, so there stdio-consolesafe.c is left out while stdio-write.c still calls
# it, and m4.exe fails to link: run 49696035486, job 153081512473 (undefined reference to
# gl_consolesafe_vfprintf and gl_consolesafe_fwrite).
#
# VARIANT:
#   released  m4 1.4.21.bcr.8 as the registry has it: the select().
#   check     m4-uses-msvcrt-check.patch over its overlay (toolchain.sh's single_version_override,
#             left out for released): USES_MSVCRT from a check compiled for the target, the program
#             rules_cc_autoconf's converter emits with the fix (sallustfire/rules_cc_autoconf,
#             branch fix/convert-msvcrt-build-time-check). The patch is that regeneration's whole
#             difference in m4's autoconf.bzl; nothing else of the entry changes.
# KIND: mingw-gcc (Bazel's MinGW-w64 GCC, wired by toolchain.sh and mingw_gcc.sh, whose
#   rules_cc_autoconf patch gives the checks the toolchain's PATH), msvc (Bazel's cl.exe), clang-cl
#   (Bazel's clang-cl toolchain with Visual Studio's LLVM from BAZEL_LLVM, wired here as the xz
#   probe's toolchain.sh wires it), mingw (the llvm module's hermetic clang, toolchain.sh).
#
# The consumer (m4_msvcrt/) also renders runtime.h from three checks of its own, compiled the same
# way: the converter's program (PROBE_USES_MSVCRT), native Windows alone, and the C runtime the
# headers name (PROBE_HEADERS_UCRT), so a UCRT toolchain can be told from an msvcrt one.
#
# Writes into OUT: <variant>-setup.txt, <variant>-build.txt (--keep_going), <variant>-outputs.txt
# (where cquery puts the two targets' files, which the rest reads from), <variant>-runtime.h,
# <variant>-results.txt (m4's USES_MSVCRT and its check, stdio-consolesafe's generated source's first
# line, m4's smoke run), and <variant>-verdict.txt, one line. Exits 0 when the build ran, whatever
# its result; the caller judges (the check variant must link and agree with runtime.h).
# Reads W, BZL, PIN_REGISTRY, USE_BAZEL_VERSION; PLATFORMS_VERSION and RULES_CC_VERSION (mingw-gcc);
# BAZEL_LLVM (clang-cl).
set -euo pipefail
[ $# = 3 ] || { echo "usage: m4_msvcrt.sh KIND VARIANT OUT"; exit 2; }
KIND=$1; V=$2; OUT=$3
case "$KIND" in mingw-gcc|msvc|clang-cl|mingw) ;; *) echo "::error::m4_msvcrt.sh: unknown kind $KIND"; exit 2 ;; esac
case "$V" in released|check) ;; *) echo "::error::m4_msvcrt.sh: unknown variant $V"; exit 2 ;; esac
P="$W/probe"
D="$W/m4-$V"
rm -rf "$D"; mkdir -p "$D" "$OUT"
cp "$P/m4_msvcrt/BUILD.bazel" "$P/m4_msvcrt/runtime.h.in" "$D/"
{
  echo 'module(name = "m4_msvcrt_probe")'
  echo
  echo 'bazel_dep(name = "m4", version = "1.4.21.bcr.8")'
  echo '# The release netcdf-c 4.10.1'"'"'s graph resolves (its own bazel_dep).'
  echo 'bazel_dep(name = "rules_cc_autoconf", version = "0.35.0")'
  echo 'bazel_dep(name = "rules_cc", version = "0.2.9")'
  echo 'bazel_dep(name = "platforms", version = "1.0.0")'
} > "$D/MODULE.bazel"
if [ "$KIND" = clang-cl ]; then
  # The xz probe's clang-cl wiring (probe/xz/toolchain.sh on ci-probe/xz-5.8.5-r4, consumer role),
  # with m4's own platforms floor: rules_cc's cc_configure extension makes local_config_cc, whose
  # clang-cl toolchain takes clang-cl.exe, lld-link.exe and llvm-lib.exe from BAZEL_LLVM, and a
  # platform with the clang-cl constraint selects it. Bazel 9 and later only: before 9,
  # @bazel_tools//tools/cpp:clang-cl is a constraint of its own, not rules_cc's.
  [ -n "${BAZEL_LLVM:-}" ] || { echo "::error::m4_msvcrt.sh: clang-cl needs BAZEL_LLVM"; exit 2; }
  [ "${USE_BAZEL_VERSION%%.*}" -ge 9 ] || { echo "::error::m4_msvcrt.sh: clang-cl rows need Bazel 9 or later"; exit 2; }
  {
    echo
    echo '# Added by the CI probe: clang-cl.'
    echo 'cc_configure = use_extension("@rules_cc//cc:extensions.bzl", "cc_configure_extension")'
    echo 'use_repo(cc_configure, "local_config_cc")'
  } >> "$D/MODULE.bazel"
  mkdir -p "$D/probe_platform"
  {
    echo '# Added by the CI probe: the platform that selects Bazel'"'"'s clang-cl toolchain.'
    echo 'platform(name = "x64_windows-clang-cl", constraint_values = ["@platforms//cpu:x86_64", "@platforms//os:windows", "@bazel_tools//tools/cpp:clang-cl"])'
  } > "$D/probe_platform/BUILD.bazel"
  {
    echo
    echo "# Added by the CI probe."
    echo "common --registry=$PIN_REGISTRY"
    echo "common --registry=https://bcr.bazel.build"
    echo "common --lockfile_mode=off"
    echo "build --verbose_failures"
    echo "common --extra_toolchains=@local_config_cc//:cc-toolchain-x64_windows-clang-cl"
    echo "common --extra_execution_platforms=//probe_platform:x64_windows-clang-cl"
    echo "common --platforms=//probe_platform:x64_windows-clang-cl"
  } >> "$D/.bazelrc"
  if [ "$V" = check ]; then bash "$P/m4_override.sh" "$D"; fi
else
  # toolchain.sh's consumer role adds the m4 override itself; released takes it out (M4_OVERRIDE=0).
  M4_OVERRIDE=1; [ "$V" = check ] || M4_OVERRIDE=0
  M4_OVERRIDE="$M4_OVERRIDE" bash "$P/toolchain.sh" "$KIND" consumer "$D" > /dev/null
  sed -i 's/^common --lockfile_mode=update$/common --lockfile_mode=off/' "$D/.bazelrc"
fi
{ echo "== $KIND, $V, Bazel $USE_BAZEL_VERSION"; echo "== MODULE.bazel"; cat "$D/MODULE.bazel"; echo "== .bazelrc"; cat "$D/.bazelrc"; } > "$OUT/$V-setup.txt"
cd "$D"
brc=0
# shellcheck disable=SC2086
$BZL build --keep_going --output_groups=+autoconf_results @m4//:m4 //:runtime_h > "$OUT/$V-build.txt" 2>&1 || brc=$?
# Where the two targets' outputs are, as cquery names them under the build's own configuration:
# bazel info bazel-bin names none under the llvm module's platforms (the mingw rows).
EXR="$($BZL info execution_root 2>/dev/null | tr -d '\r' || true)"
# shellcheck disable=SC2086
$BZL cquery --output=files '@m4//:m4 + //:runtime_h' > "$OUT/$V-outputs.txt" 2>/dev/null || true
RHREL="$(tr -d '\r' < "$OUT/$V-outputs.txt" | grep -E '(^|/)runtime\.h$' | head -1 || true)"
M4REL="$(tr -d '\r' < "$OUT/$V-outputs.txt" | grep -E '/external/m4[+~]/src/m4(\.exe)?$' | head -1 || true)"
if [ -n "$RHREL" ]; then BIN="$EXR/${RHREL%/runtime.h}"; else BIN="$($BZL info bazel-bin 2>/dev/null | tr -d '\r' || true)"; fi
RH="$BIN/runtime.h"
if [ -f "$RH" ]; then tr -d '\r' < "$RH" > "$OUT/$V-runtime.h"; else echo "/* runtime.h: not rendered */" > "$OUT/$V-runtime.h"; fi
# m4's repository folder: m4+ from Bazel 8, m4~ on 7.
MR=""
for c in "${M4REL:+$EXR/${M4REL%/src/m4*}}" "$BIN/external/m4+" "$BIN/external/m4~"; do
  if [ -n "$c" ] && [ -d "$c" ]; then MR="$c"; break; fi
done
val() { # val FILE: the "value" of a check's result file, or "none"
  if [ -f "$1" ]; then tr -d '\r\n ' < "$1" | sed -n 's/.*"value":\([^,}]*\).*/\1/p'; else echo none; fi
}
SUBST="$(val "$MR/autoconf/ac_cv_subst_USES_MSVCRT.result.cache.json")"
CHECK="$(val "$MR/autoconf/_gl_uses_msvcrt.result.cache.json")"
CS="$MR/lib/stdio-consolesafe.ac.c"
if [ -f "$CS" ]; then
  CSL="$(tr -d '\r' < "$CS" | sed -n 1p | cut -c1-120)"
  case "$CSL" in "/* lib/stdio-consolesafe.c is not compiled"*) CSC=no ;; *) CSC=yes ;; esac
else
  CSL="(no generated source)"; CSC=unknown
fi
# A constant AC_SUBST (the select()'s arms) leaves no result file of its own: its value is then the
# one the generated source's condition shows.
if [ "$SUBST" = none ]; then
  case "$CSC" in yes) SUBST="1 (a constant)" ;; no) SUBST="0 (a constant)" ;; *) SUBST="unknown" ;; esac
fi
M4X=""
for c in "$MR/src/m4.exe" "$MR/src/m4"; do [ -f "$c" ] && M4X="$c" && break; done
if [ -n "$M4X" ]; then
  printf 'define(\x60hello\x27, \x60Hello from m4\x27)hello\n' > "$OUT/smoke.m4"
  RUN="$("$M4X" "$OUT/smoke.m4" 2>&1 | tr -d '\r' | head -3 | tr '\n' ' ' || true)"
  case "$RUN" in "Hello from m4"*) LINK="links and runs" ;; *) LINK="links; its run printed: $RUN" ;; esac
else
  LINK="does not link"
fi
UNDEF="$(tr -d '\r' < "$OUT/$V-build.txt" | grep -oE "undefined reference to .gl_consolesafe_[a-z]+" | sort -u | sed 's/undefined reference to .//' | tr '\n' ' ' || true)"
rt() { # rt NAME: 1 where runtime.h defines NAME, 0 where it names it undefined, else none
  if grep -q "^#define $1 " "$OUT/$V-runtime.h"; then echo 1
  elif grep -q "$1" "$OUT/$V-runtime.h"; then echo 0
  else echo none; fi
}
PU="$(rt PROBE_USES_MSVCRT)"; PW="$(rt PROBE_NATIVE_WINDOWS)"; PH="$(rt PROBE_HEADERS_UCRT)"
{
  echo "m4 USES_MSVCRT: $SUBST"
  echo "m4 _gl_uses_msvcrt check: $CHECK"
  echo "stdio-consolesafe.c compiled: $CSC ($CSL)"
  echo "m4: $LINK${UNDEF:+; undefined: $UNDEF}"
  echo "runtime.h: PROBE_USES_MSVCRT=$PU PROBE_NATIVE_WINDOWS=$PW PROBE_HEADERS_UCRT=$PH"
  echo "build exit: $brc"
} > "$OUT/$V-results.txt"
# shellcheck disable=SC2086
$BZL shutdown > /dev/null 2>&1 || true
echo "$KIND $V (Bazel $USE_BAZEL_VERSION): USES_MSVCRT=$SUBST (check $CHECK), stdio-consolesafe.c compiled: $CSC, m4 $LINK${UNDEF:+ (undefined: $UNDEF)}; native Windows $PW, headers name UCRT $PH, converter's program $PU; build exit $brc" | tee "$OUT/$V-verdict.txt"
