#!/bin/bash
# plants.sh MODULE_ROOT KIND: plant one fault at a time in the Windows settings of the overlay's
# BUILD.bazel, build or test what the setting guards, and report what the toolchain made of it.
# KIND is msvc (cl.exe, Bazel's default Windows toolchain) or mingw (the hermetic LLVM). Report
# only: it prints a table to the job summary and exits 0, but a plant whose text is missing from the
# file counts as a failure of the plant, never as a skip. Each run of a plant and its control adds
# the same --copt, so neither reads the other's cached results and the compiler's warnings print.
# BUILD.bazel is put back after each plant.
set -uo pipefail
R=$1; KIND=$2
cd "$R" || { echo "::error::no module root at $R"; exit 1; }
C=()
[ -n "${MODE:-}" ] && C=(-c "$MODE")
cp BUILD.bazel "$W/BUILD.bazel.orig"
row() { echo "| $1 | $2 | $3 |" >> "$GITHUB_STEP_SUMMARY"; echo "PLANT $1: $2; $3"; }
{
  echo
  echo "Faults planted in the Windows settings ($KIND, report only):"
  echo
  echo "| Plant | Control (unplanted) | Planted |"
  echo "|---|---|---|"
} >> "$GITHUB_STEP_SUMMARY"

# plant NAME OLD NEW: replace OLD (which must occur) with NEW in BUILD.bazel.
plant() {
  cp "$W/BUILD.bazel.orig" BUILD.bazel
  python3 -I - "$2" "$3" <<'PY'
import sys
old, new = sys.argv[1], sys.argv[2]
s = open("BUILD.bazel", encoding="utf-8").read()
if old not in s:
    sys.exit("plant text not found: " + old)
open("BUILD.bazel", "w", encoding="utf-8").write(s.replace(old, new))
PY
}

# run NAME TAG ARGS...: run Bazel with ARGS, log to plants-NAME-TAG.txt; print exit and warnings.
run() {
  local name=$1 tag=$2; shift 2
  local log="$W/plants-$name-$tag.txt" rc=0
  $BZL "$@" > "$log" 2>&1 || rc=$?
  local warn
  warn="$(tr -d '\r' < "$log" | grep -oE "(D9002 : ignoring unknown option '[^']*'|LNK4044: unrecognized option '[^']*'|unresolved external symbol [A-Za-z0-9_]+|undefined symbol: [A-Za-z0-9_]+|unable to find library -l[a-z]+|cannot find -l[a-z]+|error: unknown argument: '[^']*')" | sort -u | sed -n 1,4p | tr '\n' ';')"
  echo "exit $rc${warn:+; $warn}"
}

# 1. The static linking that Windows gets: without LZ4_DLL_EXPORT the headers export nothing, so a
#    test that Bazel links against DLLs of the library should find none of its functions. Bazel
#    links a test against a library's DLL only with --dynamic_mode=fully: under the default the
#    plant left every link as it was, and run 1 could not catch it. So both runs add that flag, and
#    test the consumer test module, bcr_test/, which reads this BUILD.bazel through its
#    local_path_override and links nothing but lz4's own targets. (The module's own tests also link
#    the test helpers util, timefn and datagen_lib, which the setting doesn't cover; with cl.exe
#    their DLLs would export nothing too, so no control could pass there.)
n=linkstatic
if plant $n '"@platforms//os:windows": True,' '"@platforms//os:windows": False,'; then
  cp "$W/BUILD.bazel.orig" BUILD.bazel
  ctl="$(cd bcr_test && run $n control test "${C[@]}" --copt=-DLZ4_PLANT_1 --dynamic_mode=fully --enable_runfiles //...)"
  plant $n '"@platforms//os:windows": True,' '"@platforms//os:windows": False,'
  got="$(cd bcr_test && run $n planted test "${C[@]}" --copt=-DLZ4_PLANT_1 --dynamic_mode=fully --enable_runfiles //...)"
  row "library linked dynamically on Windows (bcr_test, --dynamic_mode=fully)" "$ctl" "$got"
else
  row "library linked dynamically on Windows" "-" "PLANT TEXT MISSING"
fi

# 2. No -pthread on Windows, where lz4frame.c uses Windows threads: the library's frame target with
#    its Windows arms gone, so -pthread reaches the compiler and the linker.
n=pthread
OLD='        ":multithreading_on_windows": [],
        ":multithreading_on": ["-pthread"],'
NEW='        ":multithreading_on": ["-pthread"],'
if plant $n "$OLD" "$NEW"; then
  cp "$W/BUILD.bazel.orig" BUILD.bazel
  ctl="$(run $n control build "${C[@]}" --copt=-DLZ4_PLANT_2 //programs:lz4 //tests:frametest)"
  plant $n "$OLD" "$NEW"
  got="$(run $n planted build "${C[@]}" --copt=-DLZ4_PLANT_2 //programs:lz4 //tests:frametest)"
  row "-pthread on Windows" "$ctl" "$got"
else
  row "-pthread on Windows" "-" "PLANT TEXT MISSING"
fi

# 3. cl.exe only: the amalgamation's GCC warning flags, -std=c90 and -Werror given to cl.exe.
if [ "$KIND" = msvc ]; then
  n=gccflags
  OLD='        "@rules_cc//cc/compiler:msvc-cl": [],
'
  if plant $n "$OLD" ""; then
    cp "$W/BUILD.bazel.orig" BUILD.bazel
    ctl="$(run $n control build "${C[@]}" --copt=-DLZ4_PLANT_3 //:lz4_all_c90_test)"
    plant $n "$OLD" ""
    got="$(run $n planted build "${C[@]}" --copt=-DLZ4_PLANT_3 //:lz4_all_c90_test)"
    row "GCC's flags given to cl.exe" "$ctl" "$got"
  else
    row "GCC's flags given to cl.exe" "-" "PLANT TEXT MISSING"
  fi
fi

cp "$W/BUILD.bazel.orig" BUILD.bazel
exit 0
