#!/bin/bash
# plants.sh MODULE_ROOT PLANT_CONSUMER KIND: plant one fault at a time in the Windows settings of the
# overlay's BUILD.bazel and xmlwf/BUILD.bazel (MODULE_ROOT is the release tarball with the patch and the overlay laid in;
# PLANT_CONSUMER reads it by local_path_override), build the library, its tests and the consumer's,
# and require each fault to be caught: by the build, or by flags.py on the same build's compiles.
# KIND is msvc (cl.exe, Bazel's default Windows toolchain) or mingw (the llvm module's hermetic
# clang). A control run with the file unchanged comes first and must pass both. Each run adds the
# same --copt, so it shares no cached compile with the probe's other steps and the compiler's
# warnings print. A plant whose text is missing from the file counts as a miss, never as a skip.
# Both files are put back after each plant. The table goes to the job summary; exit 1 if a plant
# is missed or the control fails.
set -uo pipefail
R=$1; P=$2; KIND=$3
PROBE="$(cd "$(dirname "$0")" && pwd)"
# Under Git Bash pwd gives /d/a/...; with MSYS_NO_PATHCONV=1 and MSYS2_ARG_CONV_EXCL=* (the workflow
# sets both) Windows' python3 gets that path as it is and can't open it. cygpath -m gives D:/a/....
if command -v cygpath > /dev/null 2>&1; then PROBE="$(cygpath -m "$PROBE")"; fi
python3 -I -c 'import sys; open(sys.argv[1]).close()' "$PROBE/flags.py" || {
  echo "::error::python3 can't open $PROBE/flags.py"; exit 1; }
C=(--copt=-DEXPAT_PROBE_PLANT)
[ -n "${MODE:-}" ] && C+=(-c "$MODE")
TARGETS=(@libexpat//... //...)
AQ="mnemonic('CppCompile', deps(@libexpat//:libexpat) + deps(@libexpat//tests:runtests) + deps(@libexpat//xmlwf:xmlwf))"
# As in the workflow's flags step: Bazel 7.4.0 and 9.3.3 don't list cl.exe's param files.
AQF=(--features=-compiler_param_file --include_param_files --output=jsonproto)
cp "$R/BUILD.bazel" "$W/BUILD.bazel.orig"
cp "$R/xmlwf/BUILD.bazel" "$W/xmlwf.BUILD.bazel.orig"
row() { echo "| $1 | $2 | $3 |" >> "$GITHUB_STEP_SUMMARY"; echo "PLANT $1: $2; $3"; }
{
  echo
  echo "Faults planted in the overlay's Windows settings ($KIND):"
  echo
  echo "| Plant | Result | What the toolchain said |"
  echo "|---|---|---|"
} >> "$GITHUB_STEP_SUMMARY"

# plant OLD NEW: replace OLD, which must occur exactly once, with NEW in a fresh copy of BUILD.bazel,
# or of xmlwf/BUILD.bazel when PF=xmlwf/BUILD.bazel; the other file is put back too.
plant() {
  cp "$W/BUILD.bazel.orig" "$R/BUILD.bazel"
  cp "$W/xmlwf.BUILD.bazel.orig" "$R/xmlwf/BUILD.bazel"
  python3 -I - "$R/${PF:-BUILD.bazel}" "$1" "$2" <<'PY'
import sys
path, old, new = sys.argv[1:]
s = open(path, encoding="utf-8").read()
if s.count(old) != 1:
    sys.exit("plant text found %d times, not once: %r" % (s.count(old), old))
open(path, "w", encoding="utf-8").write(s.replace(old, new))
PY
}

# check NAME: build, then flags.py on the build's compiles. Sets BRC, FRC and SAID. flags.py's
# own output goes to a file of its own; any exit but 0 or 1 prints it whole.
check() {
  local log="$W/plants-$1.txt" flog="$W/plants-$1.flags.txt" arc=0
  BRC=0; FRC=0
  : > "$flog"
  (cd "$P" && $BZL build "${C[@]}" --keep_going "${TARGETS[@]}") > "$log" 2>&1 || BRC=$?
  (cd "$P" && $BZL aquery "${C[@]}" "${AQF[@]}" "$AQ") > "$W/plants-$1.json" 2>> "$log" || arc=$?
  if [ "$arc" = 0 ]; then
    python3 -I "$PROBE/flags.py" "$W/plants-$1.json" "$KIND" > "$flog" 2>&1 || FRC=$?
  else
    # flags.py never ran: 3, never 1, so a failed listing can't count as a fault it caught (Bazel
    # exits 1 on an analysis error).
    echo "flags.py not run: aquery exit $arc" > "$flog"
    FRC=3
  fi
  SAID="$(tr -d '\r' < "$log" | grep -oE "(D9002 ?: ignoring unknown option '[^']*'|LNK(2019|2001|4217|4286)[^,]*symbol [^ ]+|C4273[^']*'[^']*'|C1083: [^']*'[^']*'|unresolved external symbol [A-Za-z0-9_]+|undefined symbol: [A-Za-z0-9_]+)" | sort -u | sed -n 1,3p | tr '\n' ';' || true)"
  SAID="$SAID$(tr -d '\r' < "$flog" | grep -oE "(flags: FAIL, [^,|]*|flags: CAN'T READ.*|can't open file.*|flags.py not run: .*)" | sort -u | sed -n 1,3p | cut -c1-200 | tr '\n' ';' || true)"
  echo "--- $1: build exit $BRC, flags exit $FRC"
  tr -d '\r' < "$log" | grep -iE "error|LNK[0-9]|D9002" | grep -vE '^\[[0-9,]+ /' | sed -n 1,20p || true
  if [ "$FRC" = 0 ] || [ "$FRC" = 1 ]; then
    tr -d '\r' < "$flog" | grep -E "^flags: " | sed -n 1,20p || true
  else
    tr -d '\r' < "$flog" | sed -n 1,60p
  fi
}

missed=0
check control
if [ "$BRC" = 0 ] && [ "$FRC" = 0 ]; then
  row "none (control)" "builds; flags.py passes" "${SAID:--}"
else
  row "none (control)" "FAILED: build exit $BRC, flags.py exit $FRC" "${SAID:--}"; missed=1
fi

# plant_row LABEL EXPECT OLD NEW: EXPECT is build (the build must fail) or flags (flags.py must fail).
plant_row() {
  local label=$1 expect=$2 old=$3 new=$4 name
  name="$(echo "$label" | tr -c 'a-zA-Z0-9\n' '-')"
  if ! plant "$old" "$new"; then
    row "$label" "MISSED: plant text not in ${PF:-BUILD.bazel}" "-"; missed=1; return
  fi
  check "$name"
  local got="build exit $BRC, flags.py exit $FRC"
  if { [ "$expect" = build ] && [ "$BRC" != 0 ]; } || { [ "$expect" = flags ] && [ "$FRC" = 1 ]; }; then
    row "$label" "CAUGHT by the $expect: $got" "${SAID:--}"
  else
    row "$label" "MISSED, wanted the $expect to fail: $got" "${SAID:--}"; missed=1
  fi
}

# 1. XML_STATIC gone: expat_external.h then marks the API __declspec(dllimport) under _MSC_VER, so
#    a dependent of the static library asks for DLL imports. The linker may resolve them locally
#    with a warning (LNK4217), so the build alone may not show it; flags.py does.
plant_row "XML_STATIC removed on Windows" flags \
  '"@platforms//os:windows": ["XML_STATIC"],' '"@platforms//os:windows": [],'
# 2. The Windows entropy source gone: xmlparse.c calls writeRandomBytes_rand_s on Windows.
plant_row "random_rand_s.c removed on Windows" build \
  '"@platforms//os:windows": ["lib/random_rand_s.c"],' '"@platforms//os:windows": [],'
# 3. The GNU flags on the wrong toolchain, in _LIBEXPAT_COPTS, the one select() that the library and
#    its test copy share. Each text starts at a line's start, so it can't match a deeper-indented
#    line of another select().
if [ "$KIND" = msvc ]; then
  # cl.exe given -fexceptions and -fno-strict-aliasing: it only warns (D9002).
  plant_row "GNU flags given to cl.exe" flags \
    '
    "@rules_cc//cc/compiler:msvc-cl": [],
' '
'
else
  # Keyed on the operating system, not the compiler: MinGW's clang loses them.
  plant_row "GNU flags keyed on Windows, not on the compiler" flags \
    '
    "@rules_cc//cc/compiler:clang-cl": [],
    "@rules_cc//cc/compiler:msvc-cl": [],
' '
    "@platforms//os:windows": [],
'
fi

# 4. xmlwf's file reader on Windows: unixfilemap.c needs <sys/mman.h>, which Windows lacks.
PF=xmlwf/BUILD.bazel plant_row "xmlwf's unixfilemap.c on Windows" build \
  '"@platforms//os:windows": ["readfilemap.c"],' '"@platforms//os:windows": ["unixfilemap.c"],'
# 5. xmlwf's GNU flags on the wrong toolchain, as 3 for the library.
if [ "$KIND" = msvc ]; then
  PF=xmlwf/BUILD.bazel plant_row "xmlwf's GNU flags given to cl.exe" flags \
    '        "@rules_cc//cc/compiler:msvc-cl": [],
' ''
else
  PF=xmlwf/BUILD.bazel plant_row "xmlwf's GNU flags keyed on Windows, not on the compiler" flags \
    '        "@rules_cc//cc/compiler:clang-cl": [],
        "@rules_cc//cc/compiler:msvc-cl": [],
' '        "@platforms//os:windows": [],
'
fi

# 6. xmlwf's WIN32 define. xmlwf.c includes <unistd.h> unless WIN32 is defined, and only MinGW's
#    compilers predefine it.
if [ "$KIND" = msvc ]; then
  # Gone for cl.exe: flags.py must say so; the build should stop at <unistd.h> (C1083), as the
  # third column shows.
  PF=xmlwf/BUILD.bazel plant_row "xmlwf's WIN32 removed for cl.exe" flags \
    '        "@rules_cc//cc/compiler:msvc-cl": ["WIN32"],
' ''
else
  # Keyed on Windows, not on the compiler: MinGW's compile is given WIN32 too.
  PF=xmlwf/BUILD.bazel plant_row "xmlwf's WIN32 keyed on Windows, not on the compiler" flags \
    '        "@rules_cc//cc/compiler:clang-cl": ["WIN32"],
        "@rules_cc//cc/compiler:msvc-cl": ["WIN32"],
' '        "@platforms//os:windows": ["WIN32"],
'
fi

cp "$W/BUILD.bazel.orig" "$R/BUILD.bazel"
cp "$W/xmlwf.BUILD.bazel.orig" "$R/xmlwf/BUILD.bazel"
echo "plants: $([ "$missed" = 0 ] && echo "OK, every fault caught" || echo "FAIL")"
exit "$missed"
