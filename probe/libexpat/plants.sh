#!/bin/bash
# plants.sh MODULE_ROOT PLANT_CONSUMER KIND: plant one fault at a time in the Windows settings of the
# overlay's BUILD.bazel and xmlwf/BUILD.bazel (MODULE_ROOT is the release tarball with the patch and the overlay laid in;
# PLANT_CONSUMER reads it by local_path_override), build the library, its tests and the consumer's,
# and require each fault to be caught: by the build, or by flags.py on the same build's compiles
# (which reads the flags file and the checks' results through PLANT_CONSUMER's bazel-out link).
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

# plant OLD NEW [OLD NEW]...: replace each OLD in turn, which must then occur exactly once, with its
# NEW in a fresh copy of BUILD.bazel, or of xmlwf/BUILD.bazel when PF=xmlwf/BUILD.bazel; the other
# file is put back too. Nothing is written unless every OLD is found.
plant() {
  cp "$W/BUILD.bazel.orig" "$R/BUILD.bazel"
  cp "$W/xmlwf.BUILD.bazel.orig" "$R/xmlwf/BUILD.bazel"
  python3 -I - "$R/${PF:-BUILD.bazel}" "$@" <<'PY'
import sys
path, pairs = sys.argv[1], sys.argv[2:]
if not pairs or len(pairs) % 2:
    sys.exit("plant needs OLD NEW pairs")
s = open(path, encoding="utf-8").read()
for old, new in zip(pairs[::2], pairs[1::2]):
    if s.count(old) != 1:
        sys.exit("plant text found %d times, not once: %r" % (s.count(old), old))
    s = s.replace(old, new)
open(path, "w", encoding="utf-8").write(s)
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
    python3 -I "$PROBE/flags.py" "$W/plants-$1.json" "$KIND" "$P" > "$flog" 2>&1 || FRC=$?
  else
    # flags.py never ran: 3, never 1, so a failed listing can't count as a fault it caught (Bazel
    # exits 1 on an analysis error).
    echo "flags.py not run: aquery exit $arc" > "$flog"
    FRC=3
  fi
  SAID="$(tr -d '\r' < "$log" | grep -oE "(D9002 ?: ignoring unknown option '[^']*'|LNK(2019|2001|4217|4286)[^,]*symbol [^ ]+|C4273[^']*'[^']*'|C1083: [^']*'[^']*'|unresolved external symbol [A-Za-z0-9_]+|undefined symbol: [A-Za-z0-9_]+|'[^']*' file not found|[^ :]*: No such file or directory)" | sort -u | sed -n 1,3p | tr '\n' ';' || true)"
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

# plant_row LABEL EXPECT OLD NEW [OLD NEW]...: EXPECT is build (the build must fail), flags (flags.py
# must fail) or either (one of them must).
plant_row() {
  local label=$1 expect=$2 name
  shift 2
  name="$(echo "$label" | tr -c 'a-zA-Z0-9\n' '-')"
  if ! plant "$@"; then
    row "$label" "MISSED: plant text not in ${PF:-BUILD.bazel}" "-"; missed=1; return
  fi
  check "$name"
  local got="build exit $BRC, flags.py exit $FRC"
  if { [ "$expect" != flags ] && [ "$BRC" != 0 ]; } || { [ "$expect" != build ] && [ "$FRC" = 1 ]; }; then
    row "$label" "CAUGHT by the $expect: $got" "${SAID:--}"
  else
    row "$label" "MISSED, wanted $([ "$expect" = either ] && echo "the build or flags.py" || echo "the $expect") to fail: $got" "${SAID:--}"; missed=1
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
# 3. The GNU flags on the wrong toolchain. They come from :flag_checks, which runs no check under
#    Microsoft's compilers, and :copts, which writes no flags file there; each text starts at an
#    arm's own indentation, and all three selects change (:testpat_copts too).
if [ "$KIND" = msvc ]; then
  # cl.exe's arms gone from all three: the checks run under cl.exe, which only warns about a GNU flag
  # (D9002), so the released check may call it supported, and the files name the flags. Caught if
  # the build stops, or if flags.py sees a flags file or a GNU flag on a compile.
  plant_row "GNU flags' checks and flags files under cl.exe" either \
    '        "@rules_cc//cc/compiler:msvc-cl": [],
' '' \
    '        "@rules_cc//cc/compiler:msvc-cl": {},
        "//conditions:default": _COPTS,
' '        "//conditions:default": _COPTS,
' \
    '        "@rules_cc//cc/compiler:msvc-cl": {},
        "//conditions:default": {
            flag: result
' '        "//conditions:default": {
            flag: result
'
else
  # Keyed on the operating system, not the compiler: MinGW's compilers lose the checks and the files.
  plant_row "GNU flags keyed on Windows, not on the compiler" flags \
    '        "@rules_cc//cc/compiler:clang-cl": [],
        "@rules_cc//cc/compiler:msvc-cl": [],
' '        "@platforms//os:windows": [],
' \
    '        "@rules_cc//cc/compiler:clang-cl": {},
        "@rules_cc//cc/compiler:msvc-cl": {},
        "//conditions:default": _COPTS,
' '        "@platforms//os:windows": {},
        "//conditions:default": _COPTS,
' \
    '        "@rules_cc//cc/compiler:clang-cl": {},
        "@rules_cc//cc/compiler:msvc-cl": {},
        "//conditions:default": {
            flag: result
' '        "@platforms//os:windows": {},
        "//conditions:default": {
            flag: result
'
  # The hiding flag given to :testpat too, whose shared library the tests would no longer link against.
  plant_row "-fvisibility=hidden given to the test copy" flags \
    '            if flag != "-fvisibility=hidden"
' ''
fi

# 4. xmlwf's file reader on Windows: unixfilemap.c needs <sys/mman.h>, which Windows lacks. First
#    the readers' conditions swapped, then the mmap check made to link everywhere (no mmap call).
PF=xmlwf/BUILD.bazel plant_row "xmlwf's readers swapped (unixfilemap.c on Windows)" build \
  '"readfilemap.c": "!expat_cv_func_mmap",' '"readfilemap.c": "expat_cv_func_mmap",' \
  '"unixfilemap.c": "expat_cv_func_mmap",' '"unixfilemap.c": "!expat_cv_func_mmap",'
plant_row "mmap check that links without mmap" build \
  '                "#include <sys/mman.h>",
' '' \
  '                "  void *p = mmap(NULL, 1, PROT_READ, MAP_FILE | MAP_PRIVATE, 0, (off_t)0);",
                "  return munmap(p, 1);",
' '                "  return 0;",
'
# 5. xmlwf's GNU flags: it reads the module's flags file, as the library does.
if [ "$KIND" = msvc ]; then
  PF=xmlwf/BUILD.bazel plant_row "xmlwf's GNU flags given to cl.exe" flags \
    '    copts = ["$(AUTOCONF_COPTS)"],' '    copts = ["-fexceptions", "-fno-strict-aliasing"],'
else
  PF=xmlwf/BUILD.bazel plant_row "xmlwf without the module's flags file" flags \
    '    copts = ["$(AUTOCONF_COPTS)"],' '    copts = [],'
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
