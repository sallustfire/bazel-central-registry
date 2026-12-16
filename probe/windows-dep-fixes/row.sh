#!/bin/bash
# row.sh MODULE VERSION KIND PLATFORM BAZEL [--mingw]: one probe row of one module version: its
# registry entry's presubmit tasks, built and tested with the row's toolchain, as the registry's CI
# runs them.
#
# 1. A fresh consumer, W/consumer, whose MODULE.bazel asks for MODULE at VERSION and nothing else,
#    given the row's toolchain by toolchain.sh. Its graph must resolve MODULE to VERSION.
# 2. The entry's presubmit tasks that run on this row (presubmit.py, with PLATFORM, the row's
#    platform in the presubmit's names, and BAZEL, the release or "rolling"). A task under tasks:
#    builds and tests its targets in the consumer with its own flags. A bcr_test_module task runs
#    in its module_path folder of a tree laid out afresh from the entry (layout.sh), given the row's
#    toolchain there. Builds and tests run with --keep_going, so a row shows every fault it has.
#    A task with no targets at all fails. A test run passes only if its "Executed N out of M tests"
#    line shows every test run (N = M > 0) and none skipped: a wildcard pattern quietly drops a
#    target that is incompatible with the platform, and an exit code alone would not show that.
#    Each task under tasks: also builds the module's own named targets by label (MUSTB below), so
#    a target that the wildcard would drop fails the row instead.
# 3. The modules that toolchain.sh adds to the root (DIR/probe_lifts.txt) must resolve to exactly
#    the version it names.
# 4. BoringSSL under --mingw: bssl's link action must carry -lpthread, the drafted threads fix
#    (bazel aquery, the link's parameter files included).
# --mingw: the MinGW rows. The registry's CI builds Windows with MSVC only, so no presubmit task
#    names their Bazel release: they run every task whose platform list names windows, whatever its
#    bazel list says, and flags written for Microsoft's driver take the GNU spelling (presubmit.py
#    --any-bazel --gnu-flags).
#
# ROW_EXTRA_FLAGS (from the environment, words split on spaces) go after each task's own flags, on
# every build and test of the row; the workflow says why for each row that has any.
# Reads W, BZL, REGISTRY_TREE (this run's checkout), PIN_REGISTRY, PROBE_PY and the toolchain.sh
# variables. Exit 0 when every task that
# runs passes and at least one runs.
set -uo pipefail
[ $# -ge 5 ] || { echo "usage: row.sh MODULE VERSION KIND PLATFORM BAZEL [--mingw]"; exit 2; }
MOD=$1; VER=$2; KIND=$3; PLAT=$4; PB=$5; MINGW=${6:-}
ENTRY="${REGISTRY_TREE:?REGISTRY_TREE is not set}/modules/$MOD/$VER"
SUM="${GITHUB_STEP_SUMMARY:-/dev/null}"
L="$W/logs"; mkdir -p "$L"
read -r -a XF <<< "${ROW_EXTRA_FLAGS:-}"
rd() { local x; eval "$1=()"; while IFS= read -r x || [ -n "$x" ]; do x="${x%$'\r'}"; [ -z "$x" ] || eval "$1+=(\"\$x\")"; done < "$2"; }

C="$W/consumer"
rm -rf "$C"; mkdir -p "$C"
{
  echo 'module(name = "probe_consumer")'
  echo
  echo "bazel_dep(name = \"$MOD\", version = \"$VER\")"
} > "$C/MODULE.bazel"
: > "$C/BUILD.bazel"
bash "$W/probe/toolchain.sh" "$KIND" "$MOD" "$C" || exit 2
echo "== consumer MODULE.bazel"; cat "$C/MODULE.bazel"; echo "== consumer .bazelrc"; cat "$C/.bazelrc"
(cd "$C" && $BZL mod graph) > "$L/graph.txt" 2>&1 || { tail -30 "$L/graph.txt"; echo "::error::bazel mod graph failed"; exit 1; }
tr -d '\r' < "$L/graph.txt" | grep -E '───' | grep -oE '[A-Za-z0-9_.-]+@[A-Za-z0-9_.+-]+' | sort -u > "$L/graph-modules.txt"
grep -qxF "$MOD@$VER" "$L/graph-modules.txt" || { echo "::error::the graph does not resolve $MOD to $VER: $(grep "^$MOD@" "$L/graph-modules.txt" | tr '\n' ' ')"; exit 1; }
if [ -f "$C/probe_lifts.txt" ]; then
  while IFS= read -r lift; do
    grep -qxF "$lift" "$L/graph-modules.txt" || { echo "::error::the graph does not resolve ${lift%@*} to ${lift#*@}, the version toolchain.sh adds: $(grep "^${lift%@*}@" "$L/graph-modules.txt" | tr '\n' ' ')"; exit 1; }
  done < "$C/probe_lifts.txt"
fi
echo "- Graph: $(grep -E '^(libzip|libxml2|boringssl|zlib|bzip2|xz|zstd|rules_cc|rules_cc_autoconf|platforms|llvm)@' "$L/graph-modules.txt" | tr '\n' ' ')" >> "$SUM"

A=(--platform "$PLAT" --bazel "$PB")
[ "$MINGW" != --mingw ] || A+=(--any-bazel --gnu-flags)
"$PROBE_PY" -I "$W/probe/presubmit.py" "$ENTRY/presubmit.yml" "$W/tasks" "${A[@]}" | tr -d '\r' | tee "$L/presubmit-tasks.txt"
prc=${PIPESTATUS[0]}
[ "$prc" != 2 ] || { echo "::error::presubmit.py could not read the entry's presubmit.yml"; exit 2; }
grep -E 'not run' "$L/presubmit-tasks.txt" | sed 's/^/- /' >> "$SUM" || true
[ "$prc" = 0 ] || { echo "::error::no presubmit task runs on $PLAT, Bazel $PB"; echo "- No presubmit task runs on $PLAT, Bazel $PB: the row fails" >> "$SUM"; exit 1; }

# The module's own named targets, built by label in each task under tasks: (step 2).
case "$MOD" in
  libzip) MUSTB=("@libzip//:libzip") ;;
  libxml2) MUSTB=("@libxml2//:libxml2" "@libxml2//:xmllint" "@libxml2//:xmlcatalog") ;;
  *) MUSTB=() ;;
esac
bad=0
while IFS= read -r t || [ -n "$t" ]; do
  t="${t%$'\r'}"; [ -n "$t" ] || continue
  rd BF "$W/tasks/$t/build_flags"; rd BT "$W/tasks/$t/build_targets"
  rd TF "$W/tasks/$t/test_flags"; rd TT "$W/tasks/$t/test_targets"
  P="$(tr -d '\r\n' < "$W/tasks/$t/module_path")"
  NOTE="$(tr -d '\r\n' < "$W/tasks/$t/note")"
  case "$t" in
    *-module-*)
      [ -d "$W/module-tree" ] || bash "$W/probe/layout.sh" "$ENTRY" "$W/module-tree" || { bad=1; echo "- $t: the module's tree could not be laid out" >> "$SUM"; continue; }
      rm -rf "$W/tree-$t"; cp -R "$W/module-tree" "$W/tree-$t"
      D="$W/tree-$t/$P"
      [ -f "$D/MODULE.bazel" ] || { bad=1; echo "::error::$t: no MODULE.bazel in module_path '$P'"; continue; }
      bash "$W/probe/toolchain.sh" "$KIND" "$MOD" "$D" || { bad=1; continue; }
      WHERE="test module ($P)"
      ;;
    *) D="$C"; WHERE="consumer"; BT+=(${MUSTB[@]+"${MUSTB[@]}"}) ;;
  esac
  if [ "${#BT[@]}" -eq 0 ] && [ "${#TT[@]}" -eq 0 ]; then
    bad=1; echo "::error::$t: no build or test targets"; echo "- $t: no build or test targets: fails" >> "$SUM"; continue
  fi
  rc=0; trc=0
  if [ "${#BT[@]}" -gt 0 ]; then
    (cd "$D" && $BZL build --keep_going ${BF[@]+"${BF[@]}"} ${XF[@]+"${XF[@]}"} -- "${BT[@]}") > "$L/$t-build.txt" 2>&1 || rc=$?
    tr -d '\r' < "$L/$t-build.txt" | tail -25
  fi
  if [ "${#TT[@]}" -gt 0 ]; then
    (cd "$D" && $BZL test --keep_going --nocache_test_results --test_output=errors ${TF[@]+"${TF[@]}"} ${XF[@]+"${XF[@]}"} -- "${TT[@]}") > "$L/$t-test.txt" 2>&1 || trc=$?
    tr -d '\r' < "$L/$t-test.txt" | tail -40
  fi
  EXE=
  [ "${#TT[@]}" -eq 0 ] || EXE="; $(tr -d '\r' < "$L/$t-test.txt" | grep -E '^Executed [0-9]+ out of [0-9]+ test' | tail -1 || true)"
  echo "- $t, in the $WHERE: build ${BT[*]:-(none)}: exit $rc; test ${TT[*]:-(none)}: exit $trc$EXE${NOTE:+ [$NOTE]}${XF[*]:+ [row flags: ${XF[*]}]}" >> "$SUM"
  echo "row.sh: $t: build exit $rc, test exit $trc$EXE"
  [ "$rc" = 0 ] && [ "$trc" = 0 ] || bad=1
  if [ "${#TT[@]}" -gt 0 ]; then
    n="$(echo "$EXE" | sed -nE 's/.*Executed ([0-9]+) out of ([0-9]+) test.*/\1 \2/p')"
    if [ -z "$n" ] || [ "${n% *}" != "${n#* }" ] || [ "${n% *}" = 0 ] || echo "$EXE" | grep -qi skipped; then
      bad=1; echo "::error::$t: the test run did not run every test it found${EXE:+ ($EXE)}"
      echo "- $t: not every test ran: fails" >> "$SUM"
    fi
  fi
done < "$W/tasks/tasks.txt"

if [ "$MOD" = boringssl ] && [ "$MINGW" = --mingw ]; then
  lrc=0
  (cd "$C" && $BZL aquery --include_param_files ${XF[@]+"${XF[@]}"} 'mnemonic("CppLink", @boringssl//:bssl)') > "$L/bssl-link-aquery.txt" 2>&1 || lrc=$?
  if [ "$lrc" = 0 ] && tr -d '\r' < "$L/bssl-link-aquery.txt" | grep -qE '(^|[][ ,"])-lpthread($|[][ ,"])'; then
    echo "- bssl's link carries -lpthread (the drafted threads fix)" >> "$SUM"; echo "row.sh: bssl's link carries -lpthread"
  else
    bad=1; tr -d '\r' < "$L/bssl-link-aquery.txt" | tail -20
    echo "::error::bssl's link action does not carry -lpthread (aquery exit $lrc)"; echo "- bssl's link does not carry -lpthread: fails" >> "$SUM"
  fi
fi
exit $bad
