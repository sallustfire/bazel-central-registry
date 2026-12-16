#!/bin/bash
# libzip_checks.sh KIND OUT: libzip 1.12.1's configure checks with this row's toolchain, as its
# registry entry has them and with libzip-check-symbol-exists.patch, each against upstream's own
# CMake checks run with the same compiler on this runner. Probe only: it tests the libzip fix that
# mingw_deps.sh gives the mingw rows, on every toolchain, before that fix is a libzip release.
#
# Upstream's CMakeLists.txt checks nine names with check_symbol_exists() (the header must declare
# the name, as a macro or with an address that links), and libzip's entry checks all nine with
# AC_CHECK_FUNC's bare link and no header. Where a C runtime defines one only inline in its headers,
# the two part: on the llvm module's MinGW (mingw-w64's UCRT headers) the entry finds no
# _snwprintf_s, compat.h then defines its own, and 125 of libzip's files fail to compile (run
# 49717208534). The patch gives those nine checks CMake's own program.
#
# Steps, in a fresh tree OUT/tree that asks for netcdf-c 4.10.1 (so its graph is the module rows')
# and libzip 1.12.1, wired for KIND by toolchain.sh with the libzip fix held back:
# 1. @libzip//:config as released, copied to OUT/config-released.h.
# 2. The same with a single_version_override of libzip 1.12.1 and the patch: OUT/config-patched.h.
# 3. libzip_checks.py gen: a CMake project of upstream's function and symbol checks, from the
#    CMakeLists.txt in libzip's repository as Bazel fetched it; configured with CMake (CMAKE_VERSION)
#    and the row's compiler: cl.exe from vcvars64.bat (msvc), MSYS2's GCC (mingw-gcc), the hermetic
#    clang with the compile and link flags of the row's own actions (mingw, from CC_ENV, which
#    cc_env.py wrote), or CC or gcc (gnu, for a rehearsal off Windows).
# 4. libzip_checks.py compare, each header against CMake's results: every disagreement is printed;
#    the patched header fails the step if any of the nine disagrees. A disagreement elsewhere
#    predates the patch and is shown, not judged.
# 5. A planted fault: HAVE__SNWPRINTF_S flipped in a copy of the patched header must fail step 4.
#
# Reads W, BZL, PIN_REGISTRY and CMAKE_VERSION; BAZEL_VC (msvc); CC_ENV (mingw); PLATFORMS_VERSION
# and, on Bazel 9 and later, RULES_CC_VERSION (mingw-gcc); CC (gnu, optional).
set -euo pipefail
[ $# = 2 ] || { echo "usage: libzip_checks.sh KIND OUT"; exit 2; }
KIND=$1; OUT=$2
. "$(dirname "$0")/env.sh"
case "$KIND" in msvc|mingw|mingw-gcc|gnu) ;; *) echo "::error::libzip_checks.sh: unknown kind $KIND"; exit 2 ;; esac
[ ! -e "$OUT" ] || { echo "::error::libzip_checks.sh: $OUT exists already"; exit 2; }
NINE=(HAVE__SNPRINTF HAVE__SNPRINTF_S HAVE__SNWPRINTF_S HAVE__STRICMP HAVE_LOCALTIME_R
  HAVE_LOCALTIME_S HAVE_SNPRINTF HAVE_SNPRINTF_S HAVE_STRCASECMP)
MUST=(); for n in "${NINE[@]}"; do MUST+=(--must "$n"); done
T="$OUT/tree"
mkdir -p "$T"
{
  echo 'module(name = "libzip_checks")'
  echo
  echo 'bazel_dep(name = "netcdf-c", version = "4.10.1")'
  echo 'bazel_dep(name = "libzip", version = "1.12.1")'
} > "$T/MODULE.bazel"
: > "$T/BUILD.bazel"
(cd "$T" && PROBE_LIBZIP=released bash "$W/probe/toolchain.sh" "$KIND" consumer .)

render() {
  local variant=$1 rc=0 f
  # shellcheck disable=SC2086
  (cd "$T" && $BZL build @libzip//:config) > "$OUT/build-$variant.txt" 2>&1 || rc=$?
  tr -d '\r' < "$OUT/build-$variant.txt" | tail -5
  [ "$rc" = 0 ] || { tr -d '\r' < "$OUT/build-$variant.txt" | tail -40; echo "::error::libzip's config.h ($variant) failed to build (exit $rc)"; return 1; }
  # shellcheck disable=SC2086
  f="$(cd "$T" && $BZL cquery --output=files @libzip//:config 2>/dev/null | tr -d '\r')"
  [ -f "$T/$f" ] || { echo "::error::no output file for @libzip//:config ('$f')"; return 1; }
  tr -d '\r' < "$T/$f" > "$OUT/config-$variant.h"
  # shellcheck disable=SC2086
  echo "libzip ($variant): $( (cd "$T" && $BZL mod graph 2>/dev/null) | grep -oE '(libzip|rules_cc_autoconf)@[^ ]+' | sort -u | tr '\n' ' ')"
}

render released
mkdir -p "$T/probe_libzip"
cp "$W/probe/libzip-check-symbol-exists.patch" "$T/probe_libzip/"
echo '# Added by the CI probe (libzip_checks.sh): the patch it applies to libzip 1.12.1.' > "$T/probe_libzip/BUILD.bazel"
{
  echo
  echo "# Added by the CI probe (libzip_checks.sh): libzip's checks as upstream's CMake writes them."
  echo "single_version_override("
  echo "    module_name = \"libzip\","
  echo "    patch_strip = 1,"
  echo "    patches = [\"//probe_libzip:libzip-check-symbol-exists.patch\"],"
  echo "    version = \"1.12.1\","
  echo ")"
} >> "$T/MODULE.bazel"
render patched
cmp -s "$OUT/config-released.h" "$OUT/config-patched.h" && echo "libzip_checks.sh: the patch changed no answer here"

# shellcheck disable=SC2086
OB="$(cd "$T" && $BZL info output_base 2>/dev/null | tr -d '\r')"
CML=""
for d in "$OB"/external/libzip+ "$OB"/external/libzip~; do
  [ -f "$d/CMakeLists.txt" ] && CML="$d/CMakeLists.txt" && break
done
[ -n "$CML" ] || { echo "::error::no libzip CMakeLists.txt under $OB/external"; exit 1; }
grep -q '_CHECK_SYMBOL_EXISTS' "$(dirname "$CML")/BUILD.bazel" || { echo "::error::libzip's fetched BUILD.bazel lacks the patch"; exit 1; }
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
    [ -f "${CC_ENV:-}" ] || { echo "::error::no CC_ENV file '${CC_ENV:-}' (cc_env.py)"; exit 1; }
    # shellcheck disable=SC1090
    . "$CC_ENV"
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

echo "== As released"
python3 -I "$W/probe/libzip_checks.py" compare "$OUT/cmake-results.txt" "$OUT/config-released.h" | tee "$OUT/compare-released.txt"
echo "== With libzip-check-symbol-exists.patch"
rc=0
python3 -I "$W/probe/libzip_checks.py" compare "$OUT/cmake-results.txt" "$OUT/config-patched.h" "${MUST[@]}" | tee "$OUT/compare-patched.txt" || rc=$?
python3 -I "$W/probe/libzip_checks.py" plant "$OUT/config-patched.h" HAVE__SNWPRINTF_S "$OUT/config-planted.h"
if python3 -I "$W/probe/libzip_checks.py" compare "$OUT/cmake-results.txt" "$OUT/config-planted.h" --must HAVE__SNWPRINTF_S > "$OUT/compare-planted.txt"; then
  echo "::error::the planted fault (HAVE__SNWPRINTF_S flipped) was not caught"; rc=1
else
  echo "planted fault (HAVE__SNWPRINTF_S flipped): caught"
fi
answer() { if grep -qE "^#define $1( |$)" "$2"; then echo set; else echo unset; fi; }
for n in "${NINE[@]}"; do
  v="$(sed -n "s/^$n=//p" "$OUT/cmake-results.txt")"
  case "$v" in ""|0) v="unset" ;; *) v="set" ;; esac
  echo "$n: upstream's CMake $v; as released $(answer "$n" "$OUT/config-released.h"); with the patch $(answer "$n" "$OUT/config-patched.h")"
done | tee "$OUT/nine.txt"
echo "libzip_checks.sh: $KIND: as released, $(sed -n 's/^compared \([0-9]*\): \([0-9]*\) agree, \([0-9]*\) differ.*/\3 of \1 differ/p' "$OUT/compare-released.txt") ($(sed -n 's/^differs: \([A-Z_0-9]*\):.*/\1/p' "$OUT/compare-released.txt" | tr '\n' ' ')); with the patch, $(sed -n 's/^compared \([0-9]*\): \([0-9]*\) agree, \([0-9]*\) differ.*/\3 of \1 differ/p' "$OUT/compare-patched.txt") ($(sed -n 's/^differs: \([A-Z_0-9]*\):.*/\1/p' "$OUT/compare-patched.txt" | tr '\n' ' '))"
exit $rc
