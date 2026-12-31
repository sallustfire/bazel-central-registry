#!/bin/bash
# mac_cli_basic.sh: why cli_basic_test passes or fails on this Mac. Report only: it always exits 0.
# cli_basic_test runs upstream's tests/cli/test-lz4-basic.sh, which stops at its first failure and
# removes its files. In the run before this one it stopped on every Mac at "chmod 4755", which was
# refused in Bazel's sandbox, so no Mac has run the lines after that. This prints:
# 1. what Bazel's own last run of the test logged at the lines that matter;
# 2. the machine: who runs, the folders' owners and groups, the set-user-ID programs the script reads;
# 3. whether chmod 4755 works outside a sandbox, in one with the file rules of Bazel's, and in the
#    same one with file-write-setugid allowed too, each beside a plain chmod 755;
# 4. the script again, outside Bazel, in a copy that goes on after a failure and names each command
#    that failed, in two folders: one beside Bazel's output base, where the test's own folder is, and
#    one in the runner's. Files made in a folder take its group on a Mac, and the two can differ.
# Run in the module root with BZL, MODE and W set, after the module's tests.
set -uo pipefail
LS="ls -ld"; [ "$(uname)" = Darwin ] && LS="ls -ldeO@"
note() { echo "- cli_basic_test, $*" | tee -a "$GITHUB_STEP_SUMMARY"; }

echo "== 1. Bazel's own last run (threads off)"
echo "How the tests ran; a test without the sandbox counts as local:"
grep -H 'processes:' "$W"/tests-*.txt
LOG="$PWD/bazel-testlogs/tests/cli_basic_test/test.log"
if [ -f "$LOG" ]; then
  echo "$(wc -l < "$LOG") lines; these, then the last five:"
  grep -nE '^\++ (chmod [0-7]+|test !? ?-u|lz4 -f /|wait|mkfifo) ?' "$LOG"
  tail -n 5 "$LOG"
else
  echo "no $LOG"
fi

echo "== 2. The machine"
OB="$($BZL info output_base 2>/dev/null)"
[ -n "$OB" ] || { echo "no output base"; exit 0; }
NEAR="$(mktemp -d "$(dirname "$OB")/cli.XXXXXX")"; NEAR="$(cd "$NEAR" && pwd -P)"
FAR="$(mktemp -d "$W/cli.XXXXXX")"; FAR="$(cd "$FAR" && pwd -P)"
id; echo "umask $(umask)"; df "$NEAR" "$FAR"; mount | grep -E ' (/|/private/var|/System/Volumes/Data) '
# shellcheck disable=SC2086 # LS is a command and its flags
$LS "$NEAR" "$FAR" /usr/bin/passwd /bin/su /bin/ps /usr/bin/at 2>&1

echo "== 3. Who refuses the set-user-ID bit"
RULES="(version 1)(allow default)(deny file-write*)(allow file-write* (subpath \"$NEAR\") (literal \"/dev/null\"))"
try() {  # try NAME [PREFIX...]: both chmods under PREFIX
  local name=$1 m out; shift
  for m in 755 4755; do
    rm -f "$NEAR/bit"; printf x > "$NEAR/bit"
    if out="$("$@" chmod $m "$NEAR/bit" 2>&1)"; then out=works; else out="refused: $out"; fi
    note "chmod $m, $name: $out"
  done
}
try "no sandbox" env
if command -v sandbox-exec > /dev/null; then
  try "sandbox with Bazel's file rules" sandbox-exec -p "$RULES"
  try "the same, file-write-setugid allowed" sandbox-exec -p "$RULES(allow file-write-setugid (subpath \"$NEAR\"))"
fi
rm -f "$NEAR/bit"

echo "== 4. Upstream's script, every line"
ROOT="$PWD"
file() { echo "$ROOT/$($BZL cquery -c "$MODE" --output=files "$1" 2>/dev/null | tr -d '\r')"; }
$BZL build -c "$MODE" //programs:lz4 //tests:datagen //tests:checkFrame || { echo "the programs don't build"; exit 0; }
LZ4="$(file //programs:lz4)"; DATAGEN="$(file //tests:datagen)"; CHECK="$(file //tests:checkFrame)"
# Without "set -e", with an ERR trap, which fires where "set -e" would stop; "exit 1", which follows a
# command that must fail, becomes a line that says it didn't; the files stay. The Mac's bash 3.2
# counts a command inside "case" or "if" as on the line where that starts, so the trap names it too.
awk '
  /^set -e$/ { print "set -E; trap '\''echo \"FAILED, exit $?, in what starts on line $LINENO: $BASH_COMMAND\"'\'' ERR"; next }
  /^set -x$/ { print "PS4='\''+$LINENO: '\''; set -x"; next }
  /^trap remove EXIT$/ { print ""; next }
  { gsub(/exit 1/, "echo \"FAILED, line " NR " should have failed\""); print }
' tests/cli/test-lz4-basic.sh > "$W/cli-basic-all.sh"
for d in "$NEAR" "$FAR"; do
  mkdir -p "$d/bin" "$d/work/data"
  for n in lz4 lz4c lz4cat unlz4; do ln -s "$LZ4" "$d/bin/$n"; done
  ln -s "$DATAGEN" "$d/bin/datagen"; ln -s "$CHECK" "$d/bin/checkFrame"
  ln -s "$ROOT/tests/data/goldenSamples" "$d/work/data/goldenSamples"
  # The alarm ends a script that hangs, on a FIFO say: its trace then shows the line.
  (cd "$d/work" && PATH="$d/bin:$PATH" perl -e 'alarm 120; exec @ARGV' \
    bash --posix "$W/cli-basic-all.sh" > "$d/out.txt" 2>&1 < /dev/null)
  r=$?
  n=$(grep -cE '^FAILED' "$d/out.txt")
  note "every line outside Bazel, in $d: $(grep -cE '^\++[0-9]+: ' "$d/out.txt") commands, $n failed, exit $r"
  if [ "$n" != 0 ] || [ "$r" != 0 ]; then
    grep -E '^FAILED' "$d/out.txt" | tee -a "$GITHUB_STEP_SUMMARY"
    echo "-- the whole trace"; cat "$d/out.txt"
    echo "-- the files it left"
    # shellcheck disable=SC2086
    (cd "$d/work" && $LS ./* ./tmp-tlb*/* 2>&1)
  fi
done
exit 0
