#!/bin/bash
# scripts.sh WANT OUTDIR: run each of upstream's script tests that the module wraps, in the Bazel tree
# in the current folder (netcdf-c's own tree as the root module), one `bazel run` each, as the module
# says to run them: each is a testonly cc_binary on run_test.c, which lays out the files the test
# reads under a new folder in /tmp and runs the script through the machine's sh and POSIX tools,
# which bazel test's sandbox doesn't give it (run_test.c says why). WANT is how many runners the
# tree must have; a different count fails, so that a runner that went missing can't pass unseen.
# Each runner's output goes to OUTDIR/<label>.log, and one line per runner to OUTDIR/summary.txt:
# its exit status, its seconds and its label. Exit 0 when every runner exits 0.
# Reads BZL (bazelisk and its startup options) from the environment. Keeps to Bash 3.2 (macOS).
set -u
[ $# = 2 ] || { echo "usage: scripts.sh WANT OUTDIR"; exit 2; }
WANT=$1; OUT=$2
mkdir -p "$OUT"
$BZL query "attr(srcs, 'run_test[.]c', kind(cc_binary, //...))" 2>/dev/null | tr -d '\r' | sort > "$OUT/runners.txt"
N="$(wc -l < "$OUT/runners.txt" | tr -d ' ')"
echo "== $N runners (expected $WANT), Bazel $USE_BAZEL_VERSION" | tee "$OUT/summary.txt"
[ "$N" = "$WANT" ] || { echo "::error::scripts.sh: $N script runners, expected $WANT"; exit 1; }
# Build them all first, so that one that fails to build is named once and the runs are quick.
R=()
while IFS= read -r l; do R+=("$l"); done < "$OUT/runners.txt"
rc=0
$BZL build -- "${R[@]}" > "$OUT/build.log" 2>&1 || rc=$?
tail -3 "$OUT/build.log"
[ "$rc" = 0 ] || echo "::warning::scripts.sh: building the runners exited $rc; each one is still run"
pass=0; fail=0
while IFS= read -r l; do
  n="$(echo "$l" | sed 's|^@*[^/]*//||; s|[:/]|_|g')"
  s=$(date +%s); r=0
  $BZL run --ui_event_filters=-info,-stdout,-stderr --noshow_progress "$l" > "$OUT/$n.log" 2>&1 < /dev/null || r=$?
  echo "$r $(( $(date +%s) - s ))s $l" | tee -a "$OUT/summary.txt"
  if [ "$r" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); tail -20 "$OUT/$n.log" | sed 's/^/    /'; fi
done < "$OUT/runners.txt"
echo "== $pass of $N pass, $fail fail" | tee -a "$OUT/summary.txt"
[ "$fail" = 0 ]
