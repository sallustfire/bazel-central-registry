#!/bin/bash
# fullbench_input.sh: report only. How this row's runfiles tree holds fullbench's input,
# tests/data/COPYING, and what upstream's fullbench alone makes of that entry.
#
# Bazel 7 makes each file of a Windows runfiles tree a symbolic link (build-runfiles); Bazel 8 and
# later copy the files unless --windows_enable_symlinks is set. fullbench sizes its input with
# stat(), _stat64 under cl.exe; on Bazel 7 it opened its input through the link but read its size
# as 0 and called it empty (run 1). Why is unconfirmed: Microsoft documents a size of 0 for links
# only for _wstat. The module's test now runs it on a copy in TEST_TMPDIR
# (tests/fullbench_copy_input.c); run here without TEST_TMPDIR, that program passes the runfiles
# path through as given, so this shows the entry as upstream's fullbench sees it.
#
# Run from the module root after the module's tests, with BZL, W and MODE set. Always exits 0.
set -uo pipefail
C=()
[ -n "${MODE:-}" ] && C=(-c "$MODE")
say() { echo "$*"; echo "$*" >> "$GITHUB_STEP_SUMMARY"; }
if ! $BZL build "${C[@]}" --enable_runfiles //tests:fullbench > "$W/fullbench-input-build.txt" 2>&1; then
  tr -d '\r' < "$W/fullbench-input-build.txt" | tail -n 20
  say "- fullbench's input: the build failed, nothing to report"
  exit 0
fi
BIN="$($BZL cquery "${C[@]}" --enable_runfiles --output=files //tests:fullbench 2>/dev/null | tr -d '\r')"
BIN="$PWD/$BIN"
RF="$BIN.runfiles/_main"
IN="$RF/tests/data/COPYING"
if [ ! -e "$IN" ]; then
  say "- fullbench's input: no runfiles entry at $IN"
  exit 0
fi
# PowerShell reads the entry itself: LinkType is SymbolicLink for a link, empty for a plain file.
KIND="$(powershell.exe -NoProfile -NonInteractive -Command \
  "\$i = Get-Item -LiteralPath '$(cygpath -w "$IN")'; if (\$i.LinkType) { \$i.LinkType } else { 'plain file' }" 2>&1 | tr -d '\r')"
RC=0
OUT="$(cd "$RF" && env -u TEST_TMPDIR "$BIN" --no-prompt -i0 tests/data/COPYING 2>&1)" || RC=$?
OUT="$(printf '%s\n' "$OUT" | tr -d '\r')"
printf '%s\n' "$OUT" | sed -n 1,6p
if printf '%s\n' "$OUT" | grep -E 'file is empty' > /dev/null; then
  SAW="file is empty"
else
  SAW="benchmarked the file"
fi
say "- fullbench's input in the runfiles tree: $KIND; upstream's fullbench on it directly: exit $RC, $SAW"
exit 0
