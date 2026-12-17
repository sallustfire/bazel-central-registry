#!/bin/bash
# plants.sh TREE KIND: plant one fault at a time in the module's Windows settings and require each to
# be caught. TREE is the module's source tree as the registry serves it (modtree.py) with the probe's
# //probe_check package laid in and the row's .bazelrc; KIND is msvc (cl.exe) or mingw (the llvm
# module's hermetic clang). Each run builds, with snappy as the root module, the library, its C
# binding, upstream's unit test and the config check (which refuses, at compile time, a config.h or
# snappy-stubs-public.h value other than upstream's CMake finds). A control run with BUILD.bazel
# unchanged comes first and must pass. Each run adds the same --copt, so it shares no cached compile
# with the probe's other steps and the compiler's messages print. A plant whose text isn't found
# exactly once counts as a miss, never a skip. A plant counts as caught only if the build fails and
# one of the compiler's error lines names the fault the plant makes (a pattern given with each
# plant); a build that fails for another reason counts as a miss. BUILD.bazel is put back after each
# plant. The table goes to the job summary; exit 1 if a plant is missed or the control fails.
# Windows rows only.
set -uo pipefail
T=$1; KIND=$2
C=(--copt=-DSNAPPY_PROBE_PLANT --keep_going)
[ -n "${MODE:-}" ] && C+=(-c "$MODE")
TARGETS=(//:snappy //:snappy-c //:snappy_unittest //probe_check:config_check)
cp "$T/BUILD.bazel" "$W/BUILD.bazel.orig"
row() { echo "| $1 | $2 | $3 |" >> "$GITHUB_STEP_SUMMARY"; echo "PLANT $1: $2; $3"; }
{
  echo
  echo "Faults planted in the module's Windows settings ($KIND):"
  echo
  echo "| Plant | Result | What the compiler said |"
  echo "|---|---|---|"
} >> "$GITHUB_STEP_SUMMARY"

# plant OLD NEW: replace OLD, which must occur exactly once, with NEW in a fresh copy of BUILD.bazel.
plant() {
  cp "$W/BUILD.bazel.orig" "$T/BUILD.bazel"
  python3 -I - "$T/BUILD.bazel" "$1" "$2" <<'PY'
import sys
path, old, new = sys.argv[1:]
s = open(path, encoding="utf-8", newline="").read()
if s.count(old) != 1:
    sys.exit("plant text found %d times, not once: %r" % (s.count(old), old))
open(path, "w", encoding="utf-8", newline="").write(s.replace(old, new))
PY
}

# check NAME [EXPECTED]: build; sets BRC, SAID and HIT (the first error line that matches EXPECTED,
# an extended regular expression).
check() {
  local log="$W/plants-$1.txt"
  BRC=0; HIT=
  (cd "$T" && $BZL build "${C[@]}" "${TARGETS[@]}") > "$log" 2>&1 || BRC=$?
  SAID="$(tr -d '\r' < "$log" | grep -oE "(error C[0-9]+: .*|error: .*|#error .*)" | sort -u | sed -n 1,3p | cut -c1-160 | tr '\n' ';' | tr '|' '/' || true)"
  if [ -n "${2:-}" ]; then
    HIT="$(tr -d '\r' < "$log" | grep -E '(error C[0-9]+|error):' | grep -E -- "$2" | sed -n 1p | cut -c1-160 | tr '|' '/' || true)"
  fi
  echo "--- $1: build exit $BRC"
  tr -d '\r' < "$log" | grep -iE "error" | sed -n 1,12p || true
}

missed=0
check control
if [ "$BRC" = 0 ]; then
  row "none (control)" "builds" "${SAID:--}"
else
  row "none (control)" "FAILED: build exit $BRC" "${SAID:--}"; missed=1
fi

# plant_row LABEL OLD NEW EXPECTED: the build must fail, on an error line that matches EXPECTED.
plant_row() {
  local label=$1 name
  name="$(echo "$label" | tr -c 'a-zA-Z0-9\n' '-')"
  if ! plant "$2" "$3"; then
    row "$label" "MISSED: plant text not in BUILD.bazel exactly once" "-"; missed=1; return
  fi
  check "$name" "$4"
  if [ "$BRC" = 0 ]; then
    row "$label" "MISSED: the build passed" "${SAID:--}"; missed=1
  elif [ -n "$HIT" ]; then
    row "$label" "CAUGHT: build exit $BRC, on the expected error" "$HIT"
  else
    row "$label" "MISSED: build exit $BRC, but no error line matches /$4/" "${SAID:--}"; missed=1
  fi
}

# 1. The iovec switch: Windows would include <sys/uio.h>, which neither cl.exe's nor MinGW's headers
#    have, and lose snappy's own iovec.
#    Expected: <sys/uio.h> not found, or (were a toolchain to ship it) config_check's snappy::iovec
#    missing.
# shellcheck disable=SC2016 # BUILD.bazel's own text, ${...} included.
plant_row "iovec switch: sys/uio.h on Windows too" \
  '"${HAVE_SYS_UIO_H_01}": "!_WIN32",' '"${HAVE_SYS_UIO_H_01}": "1",' \
  'sys/uio\.h|iovec'
# 2. HAVE_WINDOWS_H gone from config.h: snappy-test.h then skips windows.h. Nothing else reads it, so
#    the library and the test still build; the config check is what refuses it.
plant_row "HAVE_WINDOWS_H line removed" \
  '#if defined(_WIN32) && !defined(HAVE_WINDOWS_H)
#define HAVE_WINDOWS_H 1
#endif
' '' \
  'config: HAVE_WINDOWS_H must be 1 on Windows'
# Plants 3 to 5 change the lines that config_missing_values.patch adds to config.h, where the
# compiler works out always_inline, mmap and sysconf.
# 3. mmap and sysconf promised on Windows, both defined ahead of the probe: the unit test's
#    guard-page code then calls them.
plant_row "mmap and sysconf not withheld on Windows" \
  '#if HAVE_UNISTD_H
#  include <unistd.h>
' \
  '#define HAVE_FUNC_MMAP 1
#define HAVE_FUNC_SYSCONF 1
#if HAVE_UNISTD_H
#  include <unistd.h>
' \
  'config: HAVE_FUNC_MMAP and HAVE_FUNC_SYSCONF must be unset on Windows'
if [ "$KIND" = msvc ]; then
  # 4. The always-inline attribute given to cl.exe, which can't parse __attribute__: the GCC
  #    version test taken by every compiler without __has_attribute, not by GCC alone. Expected:
  #    the config check's refusal, or cl.exe's own error on __attribute__.
  plant_row "always-inline given to cl.exe" \
    '#elif defined(__GNUC__) && (__GNUC__ > 3 || __GNUC__ == 3 && __GNUC_MINOR__ >= 4)
#  ifndef HAVE_ATTRIBUTE_ALWAYS_INLINE
' '#else
#  ifndef HAVE_ATTRIBUTE_ALWAYS_INLINE
' \
    'config: HAVE_ATTRIBUTE_ALWAYS_INLINE must be unset for cl\.exe|__attribute__'
else
  # 4. Always-inline keyed on Windows instead of the compiler (decision 17): MinGW's clang would
  #    lose the attribute; the config check refuses that.
  plant_row "always-inline keyed on Windows, not on the compiler" \
    '#ifdef __has_attribute
#  if !defined(HAVE_ATTRIBUTE_ALWAYS_INLINE) && __has_attribute(always_inline)
' '#if defined(_WIN32)
#elif defined(__has_attribute)
#  if !defined(HAVE_ATTRIBUTE_ALWAYS_INLINE) && __has_attribute(always_inline)
' \
    'config: HAVE_ATTRIBUTE_ALWAYS_INLINE must be 1 for this compiler'
  # 5. sysconf judged by <unistd.h> alone: MinGW-w64 ships a <unistd.h> with no sysconf() and no
  #    _POSIX_VERSION. Expected: the config check's refusal, or sysconf undeclared.
  plant_row "sysconf judged by unistd.h alone" \
    '#  if !defined(HAVE_FUNC_SYSCONF) && defined(_POSIX_VERSION)' \
    '#  if !defined(HAVE_FUNC_SYSCONF)' \
    'config: HAVE_FUNC_MMAP and HAVE_FUNC_SYSCONF must be unset on Windows|sysconf'
fi

cp "$W/BUILD.bazel.orig" "$T/BUILD.bazel"
echo "plants: $([ "$missed" = 0 ] && echo "OK, every fault caught" || echo "FAIL")"
exit "$missed"
