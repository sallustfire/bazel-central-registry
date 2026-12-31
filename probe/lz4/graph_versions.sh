#!/bin/bash
# graph_versions.sh WHERE [RULES_CC]: run "bazel mod graph" in the current directory (the consumer,
# the module root or bcr_test/), print the versions the graph resolved for lz4 and its dependencies,
# add them to the job summary under WHERE and, if RULES_CC is given, fail unless the graph holds
# rules_cc at that version and no other. The module's floors are the oldest versions that pass on
# Bazel 7.2.1; other modules in the graph lift some of them, so a row names the version it should
# get (rules_cc 0.0.10 on 7.2.1, 0.1.1 on 8.x) and this checks the row really built with it.
# Run with BZL and W set. Every pipe reads its input to the end: under pipefail a reader that exits
# early (head, grep -q) can kill the writer with SIGPIPE.
set -euo pipefail
WHERE=$1; WANT=${2:-}
$BZL mod graph > "$W/graph-$WHERE.txt"
tr -d '\r' < "$W/graph-$WHERE.txt" \
  | grep -oE '(lz4|llvm|bazel_features|bazel_skylib|package_metadata|platforms|rules_cc|rules_shell)@[0-9][^ )]*' \
  | sort -u > "$W/versions-$WHERE.txt" || true
V="$(tr '\n' ' ' < "$W/versions-$WHERE.txt")"
echo "$WHERE: $V"
echo "- Graph, $WHERE: $V" >> "$GITHUB_STEP_SUMMARY"
[ -n "$WANT" ] || exit 0
GOT="$(sed -n 's/^rules_cc@//p' "$W/versions-$WHERE.txt" | tr '\n' ' ')"
if [ "$GOT" != "$WANT " ]; then
  echo "::error::$WHERE: the graph holds rules_cc ${GOT:-(none)}, expected $WANT alone"
  exit 1
fi
echo "rules_cc $WANT, as this row expects"
