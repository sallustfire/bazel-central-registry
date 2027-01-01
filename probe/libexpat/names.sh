#!/bin/bash
# names.sh DIR KIND SRC: the library under each of its names, and the files it is built into, from
# DIR, a consumer with probe/libexpat/consumer's names package. SRC is the module's source as Bazel
# fetched it. KIND is gnu (Linux, macOS), msvc (cl.exe), mingw (the llvm module's clang) or mingw-gcc.
#
# - @libexpat//:libexpat: a test that depends on it passes, with the library its header names and
#   not a system's own, whose file has the same name on Linux and macOS;
# - @libexpat//:expat: private, as in the registry's earlier versions. A dependent is refused, and
#   with Bazel's visibility check off the same test passes;
# - exports_filter = ["@libexpat//:expat"], as rules_qt 0.1.1 has it: a second shared library uses the
#   first one's copy. It builds and its test passes, except that with cl.exe only the analysis is
#   held: what a DLL exports there is the user's own .def file, so the run is shown. Bazel 7.4.0 stops
#   at a fault of its own when the exported library has a dependency of headers alone, as libexpat has.
#   That fault comes after the check of exported names, so there it must be that message, and the
#   first shared library must build;
# - the control: the same pair with the alias in exports_filter must be refused by that check;
# - names.py: what the library's files are called, and that no two files of the build collide.
# The last line is the verdict. Exit 0 if all hold, 1 if not.
set -uo pipefail
[ $# = 3 ] || { echo "usage: names.sh DIR KIND SRC"; exit 2; }
D=$1; KIND=$2; SRC=$3
PROBE="$(cd "$(dirname "$0")" && pwd)"
if command -v cygpath > /dev/null 2>&1; then PROBE="$(cygpath -m "$PROBE")"; fi
cd "$D" || exit 2
L="$W/names-last.txt"
bad=0; said=""
holds() { echo "names.sh: $1"; said="$said${said:+; }$1"; }
fails() { echo "names.sh: FAIL, $1"; bad=$((bad + 1)); }
# run ARGS: a Bazel command, its output in $L and, but for progress lines, here.
run() {
  local rc=0
  echo "== bazel $*"
  $BZL "$@" > "$L" 2>&1 || rc=$?
  tr -d '\r' < "$L" | grep -vE '^(\[|Analyzing|Loading|Computing|INFO: |WARNING: |DEBUG: |$)' | tail -25
  return $rc
}
# said_so -E|-F TEXT: the last command printed TEXT. Not grep -q, which may stop tr early and, under
# pipefail, turn a match into a failure.
said_so() { tr -d '\r' < "$L" | grep "$1" -- "$2" > /dev/null; }
# passes TARGET TEXT FLAGS...: the test runs here, not from a cache, passes, and prints TEXT.
passes() {
  local t=$1 text=$2; shift 2
  run test --test_output=all "$@" "$t" || return 1
  said_so -E "^$t +PASSED" && said_so -F "$text"
}
# refused TARGET TEXT: analysis of TARGET must stop, and with TEXT.
refused() {
  if run build --nobuild "$1"; then return 1; fi
  said_so -F "$2"
}
OWN="header 2.11.0, library expat_2.11.0"

if passes //names:by_libexpat "$OWN"; then holds ":libexpat works"; else fails "a dependent of @libexpat//:libexpat"; fi

if refused //names:by_expat "is not visible from"; then holds ":expat is private"; else fails "@libexpat//:expat isn't refused as private"; fi
if passes //names:by_expat "$OWN" --check_visibility=false; then holds ":expat works"; else fails "a dependent of @libexpat//:expat, visibility aside"; fi

NOT_EXPORTED="were linked statically by different cc_shared_libraries but not exported"
if refused //names:b_alias_shared "$NOT_EXPORTED"; then holds "the control is refused"; else fails "the control, the alias in exports_filter, isn't refused as not exported"; fi
if [ "$USE_BAZEL_VERSION" = 7.4.0 ]; then
  if run build //names:a_shared && refused //names:b_shared "programmatic error in the cc_shared_library rule"; then
    holds "exports_filter takes :expat, up to Bazel 7.4.0's own fault"
  else
    fails "exports_filter with :expat on Bazel 7.4.0"
  fi
elif [ "$KIND" = msvc ]; then
  if run build --nobuild //names:app; then holds "exports_filter takes :expat"; else fails "exports_filter with :expat"; fi
  if passes //names:app "one copy"; then holds "one copy at run time (shown only)"; else holds "the pair of DLLs DIDN'T build and run (shown only)"; fi
else
  if passes //names:app "one copy"; then holds "exports_filter takes :expat, one copy at run time"; else fails "exports_filter with :expat"; fi
fi

rc=0
$BZL aquery --output=jsonproto --noinclude_commandline \
  'deps(@libexpat//...) + deps(//names:by_libexpat) + deps(//names:a_shared)' > "$W/names-aquery.json" 2> "$L" || { tail -20 "$L"; rc=2; }
[ "$rc" != 0 ] || python3 -I "$PROBE/names.py" "$W/names-aquery.json" "$KIND" "$SRC" 2>&1 | tr -d '\r' | tee "$W/names-files.txt" || rc=$?
if [ "$rc" = 0 ]; then holds "$(sed -n '$s/^names: OK, //p' "$W/names-files.txt")"; else fails "the library's files (names.py)"; fi

if [ "$bad" = 0 ]; then echo "names.sh: OK: $said"; else echo "names.sh: FAIL, $bad problem(s), see above; held: $said"; exit 1; fi
