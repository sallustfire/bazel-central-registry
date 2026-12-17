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
#    Under MinGW GCC (KIND mingw-gcc) a bcr_test_module task reads the module as real files: before
#    anything builds there, real_path_override.py packs the laid-out tree and puts an
#    archive_override of that archive in place of the test module's local_path_override (2a). After
#    the task, a guard stops the row (exit 2) if the module's repository in the test module's output
#    base is missing, can't be read, or still leads into W, where the laid-out tree is (2b): Bazel
#    on Windows links a local_path_override's repository to its folder with a junction, and GCC
#    there then names the module's headers by their absolute paths, which Bazel refuses.
# 3. The modules that toolchain.sh adds to the root (DIR/probe_lifts.txt) must resolve to exactly
#    the version it names.
# 4. BoringSSL under --mingw: bssl's link action must carry -lpthread, the drafted threads fix
#    (bazel aquery, the link's parameter files included).
# --mingw: the MinGW rows. The registry's CI builds Windows with MSVC only, so no presubmit task
#    names their Bazel release: they run every task whose platform list names windows, whatever its
#    bazel list says, and flags written for Microsoft's driver take the GNU spelling (presubmit.py
#    --any-bazel --gnu-flags).
#
# PROBE_TRACK=N, PROBE_MINGW_TRACKED=1, PROBE_FORCE_TASKS (words): see presubmit.py's --also-track
#    and --force-task; the workflow names the rows that set them.
# PROBE_ANY_BAZEL=1 (from the environment) gives a row that isn't MinGW's --any-bazel too, for a
#    Bazel release that the presubmit's bazel list leaves out; the workflow names those rows.
# ROW_EXTRA_FLAGS (from the environment, words split on spaces) go after each task's own flags, on
# every build and test of the row; the workflow says why for each row that has any.
# Reads W, BZL, REGISTRY_TREE (this run's checkout), PIN_REGISTRY, PROBE_PY and the toolchain.sh
# variables. Exit 0 when every task that runs passes and at least one runs; 2 when the guard of
# step 2b, or the layout of step 2a, stops the row.
set -uo pipefail
[ $# -ge 5 ] || { echo "usage: row.sh MODULE VERSION KIND PLATFORM BAZEL [--mingw]"; exit 2; }
MOD=$1; VER=$2; KIND=$3; PLAT=$4; PB=$5; MINGW=${6:-}
ENTRY="${REGISTRY_TREE:?REGISTRY_TREE is not set}/modules/$MOD/$VER"
SUM="${GITHUB_STEP_SUMMARY:-/dev/null}"
L="$W/logs"; mkdir -p "$L"
read -r -a XF <<< "${ROW_EXTRA_FLAGS:-}"
rd() { local x; eval "$1=()"; while IFS= read -r x || [ -n "$x" ]; do x="${x%$'\r'}"; [ -z "$x" ] || eval "$1+=(\"\$x\")"; done < "$2"; }
# repo_link_kind DIR MODULE: what MODULE's repository is in the output base of the workspace in DIR:
# "a real folder", "a link to <kind> <target>" (the target with forward slashes) or "missing".
# Windows' junctions are read with PowerShell, as Git Bash's test -L doesn't see every kind.
repo_link_kind() {
  local ob r t
  ob="$(cd "$1" && $BZL info output_base 2>/dev/null | tr -d '\r')"
  [ -n "$ob" ] || { echo "missing"; return 0; }
  for r in "$ob/external/$2~" "$ob/external/$2+"; do
    [ -e "$r" ] || [ -L "$r" ] || continue
    if [ "${RUNNER_OS:-}" = Windows ]; then
      t="$(powershell.exe -NoProfile -Command "try { \$i = Get-Item -Force -LiteralPath '$r' -ErrorAction Stop; if (\$i.LinkType) { 'link ' + \$i.LinkType + ' ' + (\$i.Target -join ' ') } else { 'real' } } catch { 'error ' + \$_ }" 2>&1 | tr -d '\r')"
    elif [ -L "$r" ]; then
      t="link symlink $(readlink "$r")"
    else
      t="real"
    fi
    case "$t" in
      real) echo "a real folder" ;;
      "link "*) echo "a link to ${t#link }" | tr '\\' '/' ;;
      *) echo "unreadable: $t" | tr '\\' '/' ;;
    esac
    return 0
  done
  echo "missing"
}

C="$W/consumer"
rm -rf "$C" "$W/tasks"; mkdir -p "$C"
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
if [ -n "${PROBE_TRACK:-}" ]; then
  # PROBE_TRACK=N: the row's release (a release candidate of the next major) also counts as the N.x
  # track, so the row runs the tasks of the newest track the presubmit names, MinGW rows too.
  A+=(--also-track "$PROBE_TRACK")
  [ "$MINGW" != --mingw ] || A+=(--gnu-flags)
elif [ "${PROBE_ANY_BAZEL:-}" = 1 ] || [ "$MINGW" = --mingw ]; then
  # PROBE_ANY_BAZEL=1: a row on a Bazel release the presubmit's bazel list leaves out (a release
  # candidate of the next major), which runs the tasks of its platform all the same.
  A+=(--any-bazel)
  [ "$MINGW" != --mingw ] || A+=(--gnu-flags)
fi
# The MinGW rows of a release in a track the presubmit names run that track's tasks: --gnu-flags
# only, when PROBE_MINGW_TRACKED=1.
if [ "$MINGW" = --mingw ] && [ "${PROBE_MINGW_TRACKED:-}" = 1 ] && [ -z "${PROBE_TRACK:-}" ]; then
  A=(--platform "$PLAT" --bazel "$PB" --gnu-flags)
fi
[ "$KIND" != msvc ] || A+=(--msvc-flags)
# PROBE_FORCE_TASKS (words): tasks that run on this row whatever their platform list says.
for ft in ${PROBE_FORCE_TASKS:-}; do A+=(--force-task "$ft"); done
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
      if [ "$KIND" = mingw-gcc ]; then
        # Step 2a: the module as real files, before anything builds in the tree or toolchain.sh
        # writes into it (real_path_override.py says why).
        rm -f "$W/tree-$t.tar.gz"
        "$PROBE_PY" -I "$W/probe/real_path_override.py" "$D/MODULE.bazel" "$MOD" "$W/tree-$t" "$W/tree-$t.tar.gz" \
          || { echo "::error::$t: could not give the test module $MOD as a real folder"; echo "- $t: $MOD could not be given as a real folder: the row stops" >> "$SUM"; exit 2; }
        if tr -d '\r' < "$D/MODULE.bazel" | grep -qE 'local_path_override[[:space:]]*\('; then
          echo "::error::$t: the test module still has a local_path_override"; echo "- $t: a local_path_override is left: the row stops" >> "$SUM"; exit 2
        fi
        echo "- $t: $MOD as a real folder, by archive_override of the laid-out tree, packed (real_path_override.py)" >> "$SUM"
      fi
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
  if [ "${#TT[@]}" -gt 0 ] && [ "$WHERE" != consumer ]; then
    # The cases that passed by skipping (run_nihtest.py logs "SKIPPED: <case>"), read from each
    # test's log, so the summary says which cases ran on this row and which only skipped.
    TL="$(cd "$D" && $BZL info ${TF[@]+"${TF[@]}"} ${XF[@]+"${XF[@]}"} bazel-testlogs 2>/dev/null | tr -d '\r')"
    : > "$L/$t-skipped.txt"
    if [ -n "$TL" ] && [ -d "$TL" ]; then
      find "$TL" -name test.log -print 2>/dev/null | sort | while IFS= read -r f; do
        tr -d '\r' < "$f" | grep -E '^SKIPPED: ' | head -1 || true
      done > "$L/$t-skipped.txt"
      echo "row.sh: $t: $(grep -c . "$L/$t-skipped.txt" || true) cases skipped: $(sed -E 's/^SKIPPED: ([^ ]+).*/\1/' "$L/$t-skipped.txt" | tr '\n' ' ')"
      echo "- $t: $(grep -c . "$L/$t-skipped.txt" || true) cases passed by skipping: $(sed -E 's/^SKIPPED: ([^ ]+).*/\1/' "$L/$t-skipped.txt" | tr '\n' ' ')" >> "$SUM"
    else
      # No count without the logs: "0 cases" would read as a row where none skipped.
      echo "skipped cases unknown: bazel-testlogs not found (${TL:-bazel info gave no path})" > "$L/$t-skipped.txt"
      echo "row.sh: $t: skipped cases unknown: bazel-testlogs not found (${TL:-bazel info gave no path})"
      echo "- $t: skipped cases unknown: bazel-testlogs not found" >> "$SUM"
    fi
  fi
  echo "- $t, in the $WHERE: build ${BT[*]:-(none)}: exit $rc; test ${TT[*]:-(none)}: exit $trc$EXE${NOTE:+ [$NOTE]}${XF[*]:+ [row flags: ${XF[*]}]}" >> "$SUM"
  echo "row.sh: $t: build exit $rc, test exit $trc$EXE"
  [ "$rc" = 0 ] && [ "$trc" = 0 ] || bad=1
  if [ "$KIND" = mingw-gcc ] && [ "$WHERE" != consumer ]; then
    # Step 2b, the guard on the layout: the module's repository in the test module's output base must
    # exist and must not lead into this probe's work folder W, where the laid-out tree is. A real
    # folder passes; so does a link into Bazel's own repository cache, as Bazel 9 and later make
    # for an archive (the output root is outside W).
    how="$(repo_link_kind "$D" "$MOD")"
    echo "row.sh: $t: $MOD's repository in the test module's output base: $how"
    echo "- $t: $MOD's repository in the test module's output base is $how" >> "$SUM"
    lw="$(printf '%s' "$W" | tr 'A-Z\\' 'a-z/')"; lh="$(printf '%s' "$how" | tr 'A-Z\\' 'a-z/')"
    case "$lh" in
      unreadable*) echo "::error::$t: could not read $MOD's repository: $how"; echo "- $t: $MOD's repository could not be read: the row stops" >> "$SUM"; exit 2 ;;
      missing) echo "::error::$t: no repository for $MOD in the test module's output base"; echo "- $t: no repository for $MOD: the row stops" >> "$SUM"; exit 2 ;;
      *"$lw"|*"$lw"/*) echo "::error::$t: $MOD's repository still leads to the laid-out tree: $how"; echo "- $t: $MOD still leads to the laid-out tree: the row stops" >> "$SUM"; exit 2 ;;
    esac
  fi
  if [ "${#TT[@]}" -gt 0 ]; then
    n="$(echo "$EXE" | sed -nE 's/.*Executed ([0-9]+) out of ([0-9]+) test.*/\1 \2/p')"
    if [ -z "$n" ] || [ "${n% *}" != "${n#* }" ] || [ "${n% *}" = 0 ] || echo "$EXE" | grep -qi skipped; then
      bad=1; echo "::error::$t: the test run did not run every test it found${EXE:+ ($EXE)}"
      echo "- $t: not every test ran: fails" >> "$SUM"
    fi
  fi
done < "$W/tasks/tasks.txt"

if [ "$MOD" = libzip ]; then
  # Shown, not judged: the two values libzip's checks now pick on the row's toolchain, as upstream's
  # CMake checks do: zipconf.h's type include (the first of inttypes.h, stdint.h, sys/types.h found)
  # and whether src/getopt.c is compiled for the tools (only where getopt() doesn't link).
  prc=0
  (cd "$C" && $BZL build ${XF[@]+"${XF[@]}"} -- @libzip//:zipconf @libzip//src:getopt_srcs) > "$L/probed-values.txt" 2>&1 || prc=$?
  ZC="$(cd "$C" && $BZL cquery --output=files ${XF[@]+"${XF[@]}"} @libzip//:zipconf 2>/dev/null | tr -d '\r' | head -1)"
  GA="$(cd "$C" && $BZL cquery --output=files ${XF[@]+"${XF[@]}"} @libzip//src:getopt_srcs 2>/dev/null | tr -d '\r' | head -1)"
  # cquery names the files from the execution root.
  EX="$(cd "$C" && $BZL info ${XF[@]+"${XF[@]}"} execution_root 2>/dev/null | tr -d '\r')"
  if [ "$prc" = 0 ] && [ -n "$EX" ] && [ -n "$ZC" ] && [ -f "$EX/$ZC" ] && [ -n "$GA" ] && [ -f "$EX/$GA" ]; then
    inc="$(tr -d '\r' < "$EX/$ZC" | grep -E '^#include <' | tr '\n' ' ')"
    if tr -d '\r' < "$EX/$GA" | head -1 | grep -q '^#if 0'; then go="getopt() links from the C library; getopt.c not compiled"; else go="getopt() missing from the C library; getopt.c compiled"; fi
  else
    tail -20 "$L/probed-values.txt"; inc="unknown (build exit $prc)"; go="unknown (build exit $prc)"
  fi
  echo "row.sh: probed values: zipconf.h ${inc:-(no include)}; $go"
  echo "- Probed values: zipconf.h ${inc:-(no include)}; $go" >> "$SUM"
fi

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
