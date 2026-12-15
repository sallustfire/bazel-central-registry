#!/bin/bash
# covers.sh RELEASE BAZEL_FILE: exit 0 when the presubmit task's bazel list (BAZEL_FILE, one entry
# a line, as presubmit.py writes it) covers the Bazel release RELEASE, the way the registry's CI
# reads those entries: an entry equal to the release; or a track "N.x" or "N.*" whose major N is
# the release's major (7.x covers 7.4.0, 10.* covers 10.0.0rc4, which 10.* names until 10.0.0
# ships, as presubmit.yml says). "rolling" covers no fixed release. Exit 1 when nothing covers it,
# 2 on a usage error or an empty list (a task with no bazel field is a fault the run should show).
set -eu
[ $# = 2 ] || { echo "usage: covers.sh RELEASE BAZEL_FILE"; exit 2; }
V=$1; F=$2
[ -s "$F" ] || { echo "covers.sh: $F is empty"; exit 2; }
M="${V%%.*}"
while IFS= read -r e || [ -n "$e" ]; do
  e="${e%$'\r'}"
  [ "$e" != "$V" ] || exit 0
  case "$e" in
    *.x | *.\*) [ "${e%%.*}" != "$M" ] || exit 0 ;;
  esac
done < "$F"
exit 1
