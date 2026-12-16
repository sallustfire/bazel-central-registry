#!/usr/bin/env bash
# presubmit_run.sh ROW: run the pinned presubmit's tasks that apply to the probe row ROW, as the
# registry's presubmit runs them: build_targets built and test_targets tested, each with the task's
# own flags and environment.
# - Tasks under "tasks" run in the probe's consumer ($W/consumer), which reaches libyaml 0.2.7
#   through the pinned registry, as the registry's anonymous module does. Between them they must
#   run upstream's three tests, and all three must pass.
# - Tasks under "bcr_test_module" run in its module_path inside the module's source as the registry
#   serves it: the release tarball with the entry's overlay laid in. Its own .bazelrc is kept, and
#   the pinned registry, then the BCR, are added to it, as the registry's presubmit adds its own.
#   On the MinGW rows its MODULE.bazel also gets the hermetic toolchain, and its .bazelrc the
#   consumer's platform lines, so it builds for MinGW-w64 as the consumer does. On the MinGW GCC
#   row (KIND mingw-gcc) it gets Bazel's own MinGW toolchain instead, by mingw_gcc.sh, as the
#   consumer did. On the clang-cl rows its MODULE.bazel gets the consumer's clang-cl lines (platforms,
#   rules_cc's cc_configure extension, and a single_version_override of rules_cc to RULES_CC_FORCE
#   where the row requires one, since the test module has its own bazel_dep on rules_cc), its tree
#   the consumer's probe_platform package, and its .bazelrc the consumer's toolchain and platform
#   lines.
# The task's own bazel is not read: each probe row runs one Bazel. The row's compilation mode is
# added, so the opt rows run the presubmit in opt too.
# Needs W, BZL, PIN_REGISTRY and KIND (msvc, clang-cl, gnu, mingw or mingw-gcc), and MODE outside
# the MinGW jobs; PLATFORMS_VERSION too for mingw-gcc, RULES_CC_FORCE (may be empty) for clang-cl.
# Exit 0 when every task passed, 1 for a failing build or test, 2 when the probe itself could not
# run (an unreadable presubmit, a missing module_path).
set -uo pipefail

# Bash 3.2 too: macOS's /bin/bash, the shell of the Mac rows' steps, is 3.2. It has no mapfile, and
# under set -u it calls an empty array's "${A[@]}" unbound; ${A[@]+"${A[@]}"} gives nothing there.

# lines NAME FILE: the array NAME gets FILE's lines with CRs dropped, empty ones and an unended last
# one kept, as mapfile -t gives them. NAME is one of this script's own array names.
lines() {
  eval "$1=()"
  local l
  while IFS= read -r l || [ -n "$l" ]; do
    eval "$1+=(\"\$l\")"
  done < <(tr -d '\r' < "$2")
}

ROW="$1"
PS="$W/entry/presubmit.yml"
READ=(python3 -I "$W/probe/presubmit.py" "$PS")
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"

"${READ[@]}" tasks "$ROW" > "$W/presubmit-tasks.txt" || { echo "::error::probe: the presubmit could not be read"; exit 2; }
lines TASKS "$W/presubmit-tasks.txt"
[ "${#TASKS[@]}" -gt 0 ] || { echo "::error::probe: no presubmit task applies to $ROW"; exit 2; }
echo "presubmit tasks for $ROW: ${TASKS[*]}"

# The test module's home, laid out once: the tarball (checked by the step before) and the overlay.
bcr_home() {
  if [ ! -d "$W/bcrsrc" ]; then
    # By a relative name from inside $W: on Windows $W is D:/..., and GNU tar (Git Bash's) reads an
    # archive named HOST:PATH as remote ("Cannot connect to D: resolve failed").
    mkdir "$W/bcrsrc" && (cd "$W" && tar -xzf yaml-0.2.7.tar.gz -C bcrsrc --strip-components=1) || return 2
    # Only the overlay files that source.json lists, each with the hash it names, as the registry
    # lays them in; a file in overlay/ that source.json leaves out never reaches a user.
    python3 -I - "$W/entry" "$W/bcrsrc" <<'PY' || return 2
import base64, hashlib, json, os, shutil, sys
entry, dst = sys.argv[1], sys.argv[2]
src = json.load(open(os.path.join(entry, "source.json")))
if src.get("patches"):
    sys.exit("probe: source.json has patches, which this probe doesn't apply")
for name, integrity in src.get("overlay", {}).items():
    f = os.path.join(entry, "overlay", name)
    algo, _, b64 = integrity.partition("-")
    got = base64.b64encode(hashlib.new(algo, open(f, "rb").read()).digest()).decode()
    if got != b64:
        sys.exit("probe: overlay/%s does not have the hash source.json names" % name)
    os.makedirs(os.path.dirname(os.path.join(dst, name)) or dst, exist_ok=True)
    shutil.copyfile(f, os.path.join(dst, name))
    print("overlay:", name)
PY
    cmp "$W/entry/MODULE.bazel" "$W/bcrsrc/MODULE.bazel" || return 2
    MP="$("${READ[@]}" module_path | tr -d '\r')" || return 2
    T="$W/bcrsrc/$MP"
    [ -f "$T/MODULE.bazel" ] || { echo "::error::probe: no MODULE.bazel at bcr_test_module's module_path $MP"; return 2; }
    if [ "$KIND" = mingw ]; then
      { echo; cat "$W/probe/llvm_mingw_toolchain.bazel"; } >> "$T/MODULE.bazel"
    fi
    if [ "$KIND" = clang-cl ]; then
      {
        echo
        echo "# Added by the CI probe: clang-cl."
        grep -xE 'bazel_dep\(name = "platforms", version = "[^"]+"\)|cc_configure = use_extension\(.*\)|use_repo\(cc_configure, "local_config_cc"\)' "$W/consumer/MODULE.bazel"
        [ -z "${RULES_CC_FORCE:-}" ] || echo "single_version_override(module_name = \"rules_cc\", version = \"$RULES_CC_FORCE\")"
      } >> "$T/MODULE.bazel"
      [ "$(grep -cE '^(bazel_dep\(name = "platforms"|cc_configure = |use_repo\(cc_configure)' "$T/MODULE.bazel")" = 3 ] \
        || { echo "::error::probe: the consumer's clang-cl lines did not reach the test module"; return 2; }
      cp -r "$W/consumer/probe_platform" "$T/" || return 2
    fi
    {
      echo
      echo "common --registry=$PIN_REGISTRY"
      echo "common --registry=https://bcr.bazel.build"
      echo "common --lockfile_mode=update"
      echo "build --verbose_failures"
      [ -z "${MODE:-}" ] || echo "build --compilation_mode=$MODE"
      [ "$KIND" != mingw ] || grep -E '^common --(repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN|platforms|extra_execution_platforms)=' "$W/consumer/.bazelrc"
      [ "$KIND" != clang-cl ] || grep -E '^common --(extra_toolchains|platforms|extra_execution_platforms)=' "$W/consumer/.bazelrc"
    } >> "$T/.bazelrc"
    if [ "$KIND" = mingw-gcc ]; then
      bash "$W/probe/mingw_gcc.sh" wire "$T" "$PLATFORMS_VERSION" || return 2
    fi
    echo "bcr_test_module at $MP:"; cat "$T/MODULE.bazel" "$T/.bazelrc"
  fi
}

fail=0
: > "$W/presubmit-consumer-tests.txt"
for t in "${TASKS[@]}"; do
  if [[ "$t" == bcr_test_module/* ]]; then
    bcr_home || { echo "::error::probe: could not lay out the test module"; exit 2; }
    DIR="$W/bcrsrc/$("${READ[@]}" module_path | tr -d '\r')"
  else
    DIR="$W/consumer"
  fi
  for k in build_targets test_targets build_flags test_flags; do
    "${READ[@]}" get "$t" "$k" > "$W/presubmit-$k.txt" || { echo "::error::probe: $t $k could not be read"; exit 2; }
  done
  "${READ[@]}" env "$t" > "$W/presubmit-env.txt" || { echo "::error::probe: $t environment could not be read"; exit 2; }
  lines BT "$W/presubmit-build_targets.txt"
  lines TT "$W/presubmit-test_targets.txt"
  lines BF "$W/presubmit-build_flags.txt"
  lines TF "$W/presubmit-test_flags.txt"
  lines EV "$W/presubmit-env.txt"
  [ "${#BT[@]}" -gt 0 ] || [ "${#TT[@]}" -gt 0 ] || { echo "::error::probe: $t has no targets"; exit 2; }
  LOG="$W/presubmit-${t//\//-}.txt"
  echo "== $t in $DIR: build ${BT[*]:-nothing} (${BF[*]:-no flags}); test ${TT[*]:-nothing} (${TF[*]:-no flags}); env ${EV[*]:-none}" | tee "$LOG"
  brc=0; trc=0
  # shellcheck disable=SC2086 # BZL is bazelisk with its startup options, split on purpose.
  if [ "${#BT[@]}" -gt 0 ]; then
    (cd "$DIR" && env ${EV[@]+"${EV[@]}"} $BZL build ${BF[@]+"${BF[@]}"} -- "${BT[@]}") 2>&1 | tee -a "$LOG" || brc=$?
  fi
  # shellcheck disable=SC2086 # as above
  if [ "${#TT[@]}" -gt 0 ]; then
    (cd "$DIR" && env ${EV[@]+"${EV[@]}"} $BZL test --test_output=errors ${TF[@]+"${TF[@]}"} -- "${TT[@]}") 2>&1 | tee -a "$LOG" || trc=$?
  fi
  [[ "$t" == bcr_test_module/* ]] || cat "$LOG" >> "$W/presubmit-consumer-tests.txt"
  echo "- presubmit $t: build ${BT[*]:-nothing}: exit $brc; test ${TT[*]:-nothing}: exit $trc" >> "$SUMMARY"
  if [ "$brc" != 0 ] || [ "$trc" != 0 ]; then echo "::error::presubmit $t: build exit $brc, test exit $trc"; fail=1; fi
done
if ! grep -q '^bcr_test_module/' "$W/presubmit-tasks.txt"; then
  if "${READ[@]}" module_path > /dev/null 2>&1; then
    echo "- presubmit: the pinned presubmit's bcr_test_module has no task for $ROW" >> "$SUMMARY"
  else
    echo "- presubmit: no bcr_test_module in the pinned presubmit" >> "$SUMMARY"
  fi
fi
n=$(tr -d '\r' < "$W/presubmit-consumer-tests.txt" | grep -cE '^@+libyaml[~+]?//tests:test-(version|reader|nesting) +(\(cached\) )?PASSED' || true)
echo "- presubmit: $n of upstream's 3 tests passed" >> "$SUMMARY"
[ "$n" = 3 ] || { echo "::error::presubmit: $n of upstream's 3 tests passed"; fail=1; }
exit "$fail"
