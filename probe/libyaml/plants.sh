#!/bin/bash
# plants.sh MODULE_ROOT PLANT_CONSUMER KIND: plant one fault at a time in the Windows settings of the
# overlay's BUILD.bazel (MODULE_ROOT is the release tarball with the overlay laid in, as the
# registry serves the module; PLANT_CONSUMER reads it by local_path_override), build the library,
# its tests and the consumer's, and require each fault to be caught: by the build, or by flags.py
# on the same build's compiles. KIND is msvc (cl.exe, Bazel's default Windows toolchain), clang-cl
# (Visual Studio's clang-cl through Bazel's clang-cl toolchain; flags.py is given BAZEL_LLVM) or
# mingw (the llvm module's hermetic clang). A control run with the files unchanged comes first and must
# pass both. Each run adds the same --copt, so it shares no cached compile with the probe's other
# steps and the compiler's messages print. A plant whose text is missing from the file counts as a
# miss, never as a skip. BUILD.bazel and MODULE.bazel are put back after each plant. The table goes
# to the job summary; exit 1 if a plant is missed or the control fails.
set -uo pipefail
R=$1; P=$2; KIND=$3
PROBE="$(cd "$(dirname "$0")" && pwd)"
# Under Git Bash pwd gives /d/a/...; with MSYS_NO_PATHCONV=1 and MSYS2_ARG_CONV_EXCL=* (the workflow
# sets both) Windows' python3 gets that path as it is and can't open it. cygpath -m gives D:/a/....
if command -v cygpath > /dev/null 2>&1; then PROBE="$(cygpath -m "$PROBE")"; fi
python3 -I -c 'import sys; open(sys.argv[1]).close()' "$PROBE/flags.py" || {
  echo "::error::python3 can't open $PROBE/flags.py"; exit 1; }
C=(--copt=-DYAML_PROBE_PLANT)
[ -n "${MODE:-}" ] && C+=(-c "$MODE")
TARGETS=(@libyaml//... //...)
# On clang-cl the consumer's C++ test, the one compile that uses Visual Studio's C++ library, has a
# step of its own, so that library's verdict can't decide a plant's row here.
[ "$KIND" != clang-cl ] || TARGETS+=(-//:consumer_cc)
AQ="mnemonic('CppCompile', deps(@libyaml//:yaml) + deps(@libyaml//tests:all) + deps(//:all))"
# As in the workflow's flags step: Bazel 7.x and 9.x don't list cl.exe's param files.
AQF=(--features=-compiler_param_file --include_param_files --output=jsonproto)
# flags.py's third argument on the clang-cl row: the LLVM folder its compiles must come from.
FLAGS_LLVM=()
[ "$KIND" != clang-cl ] || FLAGS_LLVM=("${BAZEL_LLVM:?BAZEL_LLVM is not set}")
cp "$R/BUILD.bazel" "$W/BUILD.bazel.orig"
cp "$R/MODULE.bazel" "$W/MODULE.bazel.orig"
row() { echo "| $1 | $2 | $3 |" >> "$GITHUB_STEP_SUMMARY"; echo "PLANT $1: $2; $3"; }
{
  echo
  echo "Faults planted in the overlay's Windows settings ($KIND):"
  echo
  echo "| Plant | Result | What the toolchain said |"
  echo "|---|---|---|"
} >> "$GITHUB_STEP_SUMMARY"

# plant OLD NEW [MODULE_LINE]: replace OLD, which must occur exactly once, with NEW in a fresh copy
# of BUILD.bazel; MODULE_LINE, if given, is appended to a fresh copy of MODULE.bazel.
plant() {
  cp "$W/BUILD.bazel.orig" "$R/BUILD.bazel"
  cp "$W/MODULE.bazel.orig" "$R/MODULE.bazel"
  [ -n "${3:-}" ] && printf '\n%s\n' "$3" >> "$R/MODULE.bazel"
  python3 -I - "$R/BUILD.bazel" "$1" "$2" <<'PY'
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
  (cd "$P" && $BZL build "${C[@]}" --keep_going -- "${TARGETS[@]}") > "$log" 2>&1 || BRC=$?
  (cd "$P" && $BZL aquery "${C[@]}" "${AQF[@]}" "$AQ") > "$W/plants-$1.json" 2>> "$log" || arc=$?
  if [ "$arc" = 0 ]; then
    python3 -I "$PROBE/flags.py" "$W/plants-$1.json" "$KIND" ${FLAGS_LLVM[@]+"${FLAGS_LLVM[@]}"} > "$flog" 2>&1 || FRC=$?
  else
    # flags.py never ran: 3, never 1, so a failed listing can't count as a fault it caught (Bazel
    # exits 1 on an analysis error).
    echo "flags.py not run: aquery exit $arc" > "$flog"
    FRC=3
  fi
  SAID="$(tr -d '\r' < "$log" | grep -oE "(error C[0-9]+: [^']*'[^']*'|LNK(2019|2001|4217|4286)[^,]*symbol [^ ]+|unresolved external symbol [A-Za-z0-9_]+|undefined (symbol|reference to) [^ ]+|dllimport[^.]*)" | sort -u | sed -n 1,3p | cut -c1-160 | tr '\n' ';' || true)"
  SAID="$SAID$(tr -d '\r' < "$flog" | grep -oE "(flags: FAIL, [^,|]*|flags: CAN'T READ.*|can't open file.*|flags.py not run: .*)" | sort -u | sed -n 1,3p | cut -c1-200 | tr '\n' ';' || true)"
  echo "--- $1: build exit $BRC, flags exit $FRC"
  tr -d '\r' < "$log" | grep -iE "error|LNK[0-9]|warning C" | grep -vE '^\[[0-9,]+ /' | sed -n 1,20p || true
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

# plant_row LABEL EXPECT OLD NEW [MODULE_LINE]: EXPECT is build (the build must fail) or flags
# (flags.py must fail).
plant_row() {
  local label=$1 expect=$2 name
  name="$(echo "$label" | tr -c 'a-zA-Z0-9\n' '-')"
  if ! plant "$3" "$4" "${5:-}"; then
    row "$label" "MISSED: plant text not in BUILD.bazel" "-"; missed=1; return
  fi
  check "$name"
  local got="build exit $BRC, flags.py exit $FRC"
  if { [ "$expect" = build ] && [ "$BRC" != 0 ]; } || { [ "$expect" = flags ] && [ "$FRC" = 1 ]; }; then
    row "$label" "CAUGHT by the $expect: $got" "${SAID:--}"
  else
    row "$label" "MISSED, wanted the $expect to fail: $got" "${SAID:--}"; missed=1
  fi
}

STATIC='    defines = ["YAML_DECLARE_STATIC"],
'
if [ "$KIND" = msvc ] || [ "$KIND" = clang-cl ]; then
  # 1. The static switch gone: yaml.h declares the whole API __declspec(dllimport) for cl.exe and
  #    clang-cl alike (its _WIN32 branch), and the library's own definitions of those functions
  #    don't compile (C2491 on cl.exe; on clang-cl, dllimport on a function definition).
  plant_row "YAML_DECLARE_STATIC removed" build "$STATIC" ''
  # 2. The switch kept to the library's own compiles: the library builds, but the tests' and the
  #    consumer's calls ask for DLL imports. The linker may resolve them locally with a warning
  #    (LNK4217), so the build alone may not show it; flags.py does.
  plant_row "YAML_DECLARE_STATIC private to the library" flags \
    "$STATIC"'    implementation_deps = [":internal_hdrs"],
    # The sources read nothing else from configure.
    local_defines = [
' '    implementation_deps = [":internal_hdrs"],
    # The sources read nothing else from configure.
    local_defines = [
        "YAML_DECLARE_STATIC",
'
  # 3. CMake's MSVC define gone from this compiler's arm of the select(): warnings only, and Bazel's
  #    Windows toolchains may pass the same define to every compile anyway, so only flags.py's
  #    count of it can show it.
  if [ "$KIND" = msvc ]; then
    plant_row "_CRT_SECURE_NO_WARNINGS dropped for cl.exe" flags \
      '        "@rules_cc//cc/compiler:msvc-cl": ["_CRT_SECURE_NO_WARNINGS"],
' ''
  else
    plant_row "_CRT_SECURE_NO_WARNINGS dropped for clang-cl" flags \
      '        "@rules_cc//cc/compiler:clang-cl": ["_CRT_SECURE_NO_WARNINGS"],
' ''
  fi
else
  # 1. The static switch gone: MinGW's branch of yaml.h ignores it, so only flags.py can see it.
  plant_row "YAML_DECLARE_STATIC removed" flags "$STATIC" ''
  # 2. CMake's MSVC define keyed on Windows, not on the compiler: it would reach MinGW's clang
  #    (the playbook's audit line on Microsoft flags keyed on Windows itself). @platforms needs a
  #    bazel_dep in the planted module only.
  plant_row "_CRT_SECURE_NO_WARNINGS keyed on Windows, not on the compiler" flags \
    '        "@rules_cc//cc/compiler:clang-cl": ["_CRT_SECURE_NO_WARNINGS"],
        "@rules_cc//cc/compiler:msvc-cl": ["_CRT_SECURE_NO_WARNINGS"],
' '        "@platforms//os:windows": ["_CRT_SECURE_NO_WARNINGS"],
' 'bazel_dep(name = "platforms", version = "0.0.10")'
fi

cp "$W/BUILD.bazel.orig" "$R/BUILD.bazel"
cp "$W/MODULE.bazel.orig" "$R/MODULE.bazel"
echo "plants: $([ "$missed" = 0 ] && echo "OK, every fault caught" || echo "FAIL")"
exit "$missed"
