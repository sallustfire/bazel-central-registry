#!/bin/bash
# test-frameMT-quick, which the module runs as a shell test where a POSIX shell exists: frameMT and
# frameMT-nomt compress the same frames with and without threads in the frame code, check that each
# decodes, and print a digest of them, which must be the same. Run from the module root, with BZL
# set and, in the "probe" job, MODE; the two programs are built as the module's tests build them.
set -euo pipefail
C=()
[ -n "${MODE:-}" ] && C=(-c "$MODE")
$BZL build "${C[@]}" //tests:frame_mt //tests:frame_mt_nomt
A="$($BZL cquery "${C[@]}" --output=files //tests:frame_mt 2>/dev/null | tr -d '\r')"
B="$($BZL cquery "${C[@]}" --output=files //tests:frame_mt_nomt 2>/dev/null | tr -d '\r')"
"$A" -q | tr -d '\r' > "$W/mt.digest"
"$B" -q | tr -d '\r' > "$W/nomt.digest"
cat "$W/mt.digest"
grep -qiE 'digest' "$W/mt.digest" || { echo "::error::frame_mt printed no digest"; exit 1; }
if cmp "$W/mt.digest" "$W/nomt.digest"; then
  echo "- Threaded against unthreaded frames: same digest ($(grep -i digest "$W/mt.digest" | sed -n 1p))" >> "$GITHUB_STEP_SUMMARY"
else
  cat "$W/nomt.digest"
  echo "::error::frame_mt and frame_mt_nomt printed different digests"
  echo "- Threaded against unthreaded frames: DIFFERENT digests" >> "$GITHUB_STEP_SUMMARY"
  exit 1
fi
