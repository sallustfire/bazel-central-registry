#!/bin/bash
# programs.sh: run each program that presubmit.sh built once. xz compresses in two threads, in
# blocks, so that its threaded encoder and decoder run. Writes PROGRAMS (cquery's paths, relative to
# the consumer's folder) to GITHUB_ENV, for manifests.sh. Reads W and BZL.
set -euo pipefail
cd "$W/consumer"
file_of() { $BZL cquery --output=files "$1" 2>/dev/null | tr -d '\r'; }
X="$(file_of @xz//:xz)"; D="$(file_of @xz//:xzdec)"; L="$(file_of @xz//:lzmadec)"; I="$(file_of @xz//:lzmainfo)"
head -c 300000 "$W/xz-5.8.5.tar.gz" > "$W/in.bin"
"$X" --version
"$X" -T2 --block-size=65536 -c "$W/in.bin" > "$W/in.bin.xz"
BLOCKS="$("$X" --robot --list "$W/in.bin.xz" | tr -d '\r' | awk '$1 == "file" { print $3 }')"
[ "$BLOCKS" = 5 ] || { echo "::error::xz -T2 wrote $BLOCKS blocks of 65536 bytes for 300000, expected 5"; exit 1; }
"$X" -T2 -dc "$W/in.bin.xz" > "$W/out-mt.bin"
cmp "$W/out-mt.bin" "$W/in.bin"
"$D" "$W/in.bin.xz" > "$W/out.bin"
cmp "$W/out.bin" "$W/in.bin"
"$X" -c --format=lzma "$W/in.bin" > "$W/in.bin.lzma"
"$L" "$W/in.bin.lzma" > "$W/out-lzma.bin"
cmp "$W/out-lzma.bin" "$W/in.bin"
"$I" "$W/in.bin.lzma"
echo "- Programs: $("$X" --version | tr -d '\r' | sed -n 1p); xz in two threads ($BLOCKS blocks), xzdec and lzmadec round trips equal" >> "$GITHUB_STEP_SUMMARY"
echo "PROGRAMS=$X $D $L $I" >> "$GITHUB_ENV"
