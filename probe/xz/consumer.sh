#!/bin/bash
# consumer.sh NAME@VERSION...: write a fresh consumer of xz 5.8.5 in $W/consumer, with the row's
# toolchain, and check that its graph resolves each NAME@VERSION given (graph_check.py).
# Reads W, BZL, KIND, PIN_REGISTRY and what toolchain.sh reads.
set -euo pipefail
mkdir -p "$W/consumer"
cd "$W/consumer"
{
  echo 'module(name = "xz_probe_consumer")'
  echo
  echo 'bazel_dep(name = "xz", version = "5.8.5")'
} > MODULE.bazel
: > BUILD.bazel
bash "$W/probe/toolchain.sh" "$KIND" consumer .
cat MODULE.bazel .bazelrc
$BZL mod graph > "$W/graph.txt"
grep -oE '(xz|llvm|rules_cc|rules_cc_autoconf|platforms|bazel_skylib|package_metadata|rules_shell)@[^ ]+' "$W/graph.txt" | sort -u | tr '\n' ' '; echo
rc=0
python3 -I "$W/probe/graph_check.py" "$W/graph.txt" "$@" 2>&1 | tr -d '\r' | tee "$W/graph-check.txt" || rc=$?
echo "- Graph ($*): $(sed -n '$p' "$W/graph-check.txt")" >> "$GITHUB_STEP_SUMMARY"
exit $rc
