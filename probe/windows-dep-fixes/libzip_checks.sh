#!/bin/bash
# libzip_checks.sh KIND OUT: libzip's configure checks with this row's toolchain, as released
# (1.12.1) and as drafted (1.12.1.bcr.1), each against upstream libzip's own CMake checks run with
# the same compiler on this runner.
#
# What the draft changes in the checks:
# - Upstream's CMakeLists.txt checks nine names with check_symbol_exists(): the header must declare
#   the name, as a macro or with an address that links. 1.12.1 checks them with a bare link and no
#   header, so where a C runtime defines one only inline in its headers (mingw-w64's UCRT headers,
#   for _snprintf_s, _snwprintf_s and localtime_s) it finds none of them, and libzip's compat.h then
#   defines its own _snwprintf_s over the header's. 1.12.1.bcr.1 gives the nine CMake's program.
# - Upstream checks GetSecurityInfo with check_function_exists(), which links CMake's standard
#   libraries, advapi32 among them under Microsoft's linker. 1.12.1's check links no advapi32, so
#   under MSVC it answers "no" where CMake answers "yes". 1.12.1.bcr.1's check links what the
#   library links, advapi32 on Windows. HAVE_GETSECURITYINFO must read "set" under MSVC, as CMake's.
#
# Steps, in two fresh consumers wired for KIND by toolchain.sh (with its libzip lines for MinGW):
# 1. @libzip//:config of libzip 1.12.1, copied to OUT/config-released.h. 1.12.1 names
#    rules_cc_autoconf 0.15.0, whose own checker tool doesn't compile on a MinGW execution platform
#    (file_util.h opens files with std::ofstream(std::wstring), which only Microsoft's standard
#    library has). So this consumer also asks for rules_cc_autoconf AUTOCONF_FLOOR, the draft's
#    floor, on every kind: the two headers then differ only by libzip's own checks.
# 2. @libzip//:config of libzip 1.12.1.bcr.1, copied to OUT/config-drafted.h. Its graph must
#    resolve rules_cc_autoconf to exactly AUTOCONF_FLOOR, so the draft's own floor is what ran.
# 3. libzip_checks.py gen: a CMake project of upstream's function and symbol checks, from the
#    CMakeLists.txt in libzip's archive as Bazel fetched it, configured with CMake (CMAKE_VERSION)
#    and the row's compiler: cl.exe from vcvars64.bat (msvc), MSYS2's GCC (mingw-gcc), the hermetic
#    clang with the compile and link flags of the row's own actions (mingw, from cc_env.py, run on
#    the drafted consumer's //:smoke), or CC or gcc (gnu, for a rehearsal off Windows).
# 4. libzip_checks.py compare, each header against CMake's results, every disagreement printed. The
#    drafted header fails the step if any of the nine or HAVE_GETSECURITYINFO disagrees; the
#    released header's disagreements are shown, not judged.
# 5. Two planted faults, HAVE__SNWPRINTF_S and HAVE_GETSECURITYINFO each flipped in a copy of the
#    drafted header: step 4 must fail on each.
# 6. Floors, so that a CMake run where every check fails, and a header that agrees with it, can't
#    pass: CMake must find _snprintf and _stricmp on Windows (snprintf and strcasecmp on gnu), and
#    under MSVC both CMake and 1.12.1.bcr.1's header must have HAVE_GETSECURITYINFO set.
#
# Reads W, BZL, PIN_REGISTRY, CMAKE_VERSION; BAZEL_VC (msvc); USE_BAZEL_VERSION, PLATFORMS_VERSION
# and RULES_CC_VERSION (mingw-gcc), and PROBE_AUTOCONF and PROBE_ACTION_PATH (toolchain.sh); CC
# (gnu, optional).
set -euo pipefail
[ $# = 2 ] || { echo "usage: libzip_checks.sh KIND OUT"; exit 2; }
KIND=$1; OUT=$2
. "$(dirname "$0")/env.sh"
case "$KIND" in msvc|mingw|mingw-gcc|gnu) ;; *) echo "::error::libzip_checks.sh: unknown kind $KIND"; exit 2 ;; esac
[ ! -e "$OUT" ] || { echo "::error::libzip_checks.sh: $OUT exists already"; exit 2; }
NAMES=(HAVE__SNPRINTF HAVE__SNPRINTF_S HAVE__SNWPRINTF_S HAVE__STRICMP HAVE_LOCALTIME_R
  HAVE_LOCALTIME_S HAVE_SNPRINTF HAVE_SNPRINTF_S HAVE_STRCASECMP HAVE_GETSECURITYINFO)
MUST=(); for n in "${NAMES[@]}"; do MUST+=(--must "$n"); done
mkdir -p "$OUT"

# The draft's floor, or the release a row sweeps (PROBE_AUTOCONF; toolchain.sh lifts to it).
AUTOCONF_FLOOR="${PROBE_AUTOCONF:-0.26.0}"
render() {
  local variant=$1 version=$2 T="$OUT/tree-$1" rc=0 f g
  mkdir -p "$T"
  {
    echo 'module(name = "libzip_checks")'
    echo
    echo "bazel_dep(name = \"libzip\", version = \"$version\")"
    echo "bazel_dep(name = \"rules_cc\", version = \"0.2.9\")"
    if [ "$variant" = released ]; then
      echo "# libzip_checks.sh: 1.12.1's rules_cc_autoconf 0.15.0 doesn't build on a MinGW host; the draft's floor."
      echo "bazel_dep(name = \"rules_cc_autoconf\", version = \"$AUTOCONF_FLOOR\")"
    fi
  } > "$T/MODULE.bazel"
  {
    echo 'load("@rules_cc//cc:cc_binary.bzl", "cc_binary")'
    echo
    echo 'cc_binary('
    echo '    name = "smoke",'
    echo '    srcs = ["smoke.c"],'
    echo ')'
  } > "$T/BUILD.bazel"
  printf 'int main(void) { return 0; }\n' > "$T/smoke.c"
  bash "$W/probe/toolchain.sh" "$KIND" libzip "$T"
  # shellcheck disable=SC2086
  (cd "$T" && $BZL build @libzip//:config) > "$OUT/build-$variant.txt" 2>&1 || rc=$?
  tr -d '\r' < "$OUT/build-$variant.txt" | tail -5
  [ "$rc" = 0 ] || { tr -d '\r' < "$OUT/build-$variant.txt" | tail -40; echo "::error::libzip $version's config.h failed to build (exit $rc)"; return 1; }
  # shellcheck disable=SC2086
  f="$(cd "$T" && $BZL cquery --output=files @libzip//:config 2>/dev/null | tr -d '\r')"
  [ -f "$T/$f" ] || { echo "::error::no output file for @libzip//:config ('$f')"; return 1; }
  tr -d '\r' < "$T/$f" > "$OUT/config-$variant.h"
  # shellcheck disable=SC2086
  # shellcheck disable=SC2086
  g="$( (cd "$T" && $BZL mod graph 2>/dev/null) | tr -d '\r' | grep -oE '(libzip|rules_cc_autoconf)@[^ ]+' | sort -u | tr '\n' ' ')"
  echo "libzip ($variant): $g"
  case " $g" in
    *" rules_cc_autoconf@$AUTOCONF_FLOOR "*) ;;
    *) echo "::error::libzip $version's graph does not resolve rules_cc_autoconf to $AUTOCONF_FLOOR: $g"; return 1 ;;
  esac
}

render released 1.12.1
render drafted 1.12.1.bcr.1
T="$OUT/tree-drafted"
# shellcheck disable=SC2086
OB="$(cd "$T" && $BZL info output_base 2>/dev/null | tr -d '\r')"
CML=""
for d in "$OB"/external/libzip+ "$OB"/external/libzip~; do
  [ -f "$d/CMakeLists.txt" ] && CML="$d/CMakeLists.txt" && break
done
[ -n "$CML" ] || { echo "::error::no libzip CMakeLists.txt under $OB/external"; exit 1; }
grep -q '_ADVAPI32_LINKOPTS' "$(dirname "$CML")/BUILD.bazel" || { echo "::error::the fetched libzip is not 1.12.1.bcr.1"; exit 1; }

if [ "$KIND" = mingw ]; then
  # shellcheck disable=SC2086
  (cd "$T" && $BZL build //:smoke && $BZL aquery --include_param_files --output=jsonproto 'mnemonic("CppCompile|CppLink", //:smoke)') > "$OUT/aquery-smoke.json" 2> "$OUT/aquery-smoke.err" \
    || { tail -30 "$OUT/aquery-smoke.err"; echo "::error::the smoke program's actions could not be read"; exit 1; }
  # shellcheck disable=SC2086
  ER="$(cd "$T" && $BZL info execution_root 2>/dev/null | tr -d '\r')"
  python3 -I "$W/probe/cc_env.py" "$OUT/aquery-smoke.json" "$ER" "$OUT/cc.env"
fi
(cd "$OUT/tree-released" && $BZL shutdown) > /dev/null 2>&1 || true
(cd "$T" && $BZL shutdown) > /dev/null 2>&1 || true
mkdir -p "$OUT/cmake-src"
python3 -I "$W/probe/libzip_checks.py" gen "$CML" "$OUT/cmake-src"

cmake_tools
A=(-G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA_BIN")
case "$KIND" in
  gnu)
    A+=(-DCMAKE_C_COMPILER="${CC:-gcc}")
    ;;
  msvc)
    msvc_env "$OUT"
    A+=(-DCMAKE_C_COMPILER=cl.exe)
    ;;
  mingw-gcc)
    msys2_path
    A+=(-DCMAKE_C_COMPILER="$(cygpath -m "$(command -v gcc)")")
    ;;
  mingw)
    # shellcheck disable=SC1091
    . "$OUT/cc.env"
    read -r -a CCW <<< "$CC"
    A+=(-DCMAKE_C_COMPILER="${CCW[0]}" -DCMAKE_C_FLAGS="${CCW[*]:1}" -DCMAKE_EXE_LINKER_FLAGS="$LDFLAGS")
    ;;
esac
rc=0
"$CMAKE_BIN" -S "$OUT/cmake-src" -B "$OUT/cmake-build" "${A[@]}" > "$OUT/cmake.txt" 2>&1 || rc=$?
grep -E 'The C compiler identification' "$OUT/cmake.txt" | tr -d '\r' || true
if [ "$rc" != 0 ] || [ ! -s "$OUT/cmake-build/results.txt" ]; then
  tr -d '\r' < "$OUT/cmake.txt" | tail -40
  echo "::error::upstream's CMake checks failed (exit $rc)"
  exit 1
fi
tr -d '\r' < "$OUT/cmake-build/results.txt" > "$OUT/cmake-results.txt"

echo "== libzip 1.12.1 (released)"
python3 -I "$W/probe/libzip_checks.py" compare "$OUT/cmake-results.txt" "$OUT/config-released.h" | tee "$OUT/compare-released.txt"
echo "== libzip 1.12.1.bcr.1 (drafted)"
rc=0
python3 -I "$W/probe/libzip_checks.py" compare "$OUT/cmake-results.txt" "$OUT/config-drafted.h" "${MUST[@]}" | tee "$OUT/compare-drafted.txt" || rc=$?
for n in HAVE__SNWPRINTF_S HAVE_GETSECURITYINFO; do
  python3 -I "$W/probe/libzip_checks.py" plant "$OUT/config-drafted.h" "$n" "$OUT/config-planted-$n.h"
  if python3 -I "$W/probe/libzip_checks.py" compare "$OUT/cmake-results.txt" "$OUT/config-planted-$n.h" "${MUST[@]}" > "$OUT/compare-planted-$n.txt"; then
    echo "::error::the planted fault ($n flipped) was not caught"; rc=1
  else
    echo "planted fault ($n flipped): caught"
  fi
done
answer() { if grep -qE "^#define $1( |$)" "$2"; then echo set; else echo unset; fi; }
for n in "${NAMES[@]}"; do
  v="$(sed -n "s/^$n=//p" "$OUT/cmake-results.txt")"
  case "$v" in ""|0) v="unset" ;; *) v="set" ;; esac
  echo "$n: upstream's CMake $v; 1.12.1 $(answer "$n" "$OUT/config-released.h"); 1.12.1.bcr.1 $(answer "$n" "$OUT/config-drafted.h")"
done | tee "$OUT/names.txt"
cm() { sed -n "s/^$1=//p" "$OUT/cmake-results.txt"; }
case "$KIND" in gnu) FLOOR=(HAVE_SNPRINTF HAVE_STRCASECMP) ;; *) FLOOR=(HAVE__SNPRINTF HAVE__STRICMP) ;; esac
for n in "${FLOOR[@]}"; do
  case "$(cm "$n")" in ""|0) echo "::error::upstream's CMake did not find $n, which this toolchain has: its checks did not run as they should"; rc=1 ;; esac
done
if [ "$KIND" = msvc ]; then
  case "$(cm HAVE_GETSECURITYINFO)" in ""|0) echo "::error::under MSVC, upstream's CMake does not find GetSecurityInfo"; rc=1 ;; esac
  grep -qE '^#define HAVE_GETSECURITYINFO( |$)' "$OUT/config-drafted.h" || { echo "::error::under MSVC, 1.12.1.bcr.1's header does not set HAVE_GETSECURITYINFO"; rc=1; }
fi
count() { sed -n 's/^compared \([0-9]*\): \([0-9]*\) agree, \([0-9]*\) differ.*/\3 of \1 differ/p' "$1"; }
names_of() { sed -n 's/^differs: \([A-Z_0-9]*\):.*/\1/p' "$1" | tr '\n' ' '; }
echo "libzip_checks.sh: $KIND: 1.12.1, $(count "$OUT/compare-released.txt") ($(names_of "$OUT/compare-released.txt")); 1.12.1.bcr.1, $(count "$OUT/compare-drafted.txt") ($(names_of "$OUT/compare-drafted.txt"))"
exit $rc
