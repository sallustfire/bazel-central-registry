#!/bin/bash
# ask.sh COMMAND ARG...: one Bazel command whose output another step reads (info, query, cquery, mod,
# version), run in the current folder. Prints what it printed, carriage returns dropped. Its error
# output goes to W/ask.txt, which every row uploads, with one line for each try. A command that fails
# or prints nothing is tried once more; the second time, its error output is shown and this fails.
# An empty answer whose error is thrown away can't be explained afterwards: on 10.0.0rc4, `bazel info
# bazel-testlogs` and `bazel-bin` print none where .bazelrc's --platforms names @llvm, as the mingw
# kind's does. So on that kind the probe asks `info` only for execution_root and output_base, which work.
# Reads W and BZL (bazelisk and its startup options) from the environment. Keeps to Bash 3.2 (macOS).
set -u
[ $# -ge 1 ] || { echo "usage: ask.sh COMMAND ARG..." >&2; exit 2; }
LOG="${W:?}/ask.txt"; E="$W/ask.err"
for try in 1 2; do
  rc=0
  # shellcheck disable=SC2086
  out="$(${BZL:?} "$@" 2> "$E" < /dev/null)" || rc=$?
  out="$(printf '%s' "$out" | tr -d '\r')"
  { echo "== try $try: $*: exit $rc, ${#out} characters"; tr -d '\r' < "$E"; } >> "$LOG"
  if [ "$rc" = 0 ] && [ -n "$out" ]; then printf '%s\n' "$out"; exit 0; fi
  [ "$try" = 2 ] || sleep "${ASK_WAIT:-5}"
done
tr -d '\r' < "$E" | tail -30 >&2
echo "::error::ask.sh: bazel $* failed or printed nothing, twice (exit $rc, ${#out} characters)" >&2
exit 1
