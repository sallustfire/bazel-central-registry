#!/bin/bash
# neon_check.sh OBJECT CRC LABEL: disassemble one compiled snappy.cc object and require NEON's table
# lookup (tbl, from vqtbl1q_u8) in it, and the CRC32-C instruction (crc32cw) exactly when CRC is "yes"
# (macOS arm64, where the compiler's default target has CRC32) or absent when "no" (Linux's generic
# aarch64 baseline). Built in fastbuild, so the compiler vectorizes nothing itself: a tbl can only
# come from snappy's NEON code. Prints one line, "neon: OK ..." or "neon: FAIL ...", and exits 0 or
# 1; 2 when the object can't be read (never 1, so that a broken listing can't pass as a caught
# fault). Written for Bash 3.2 (macOS's /bin/bash).
set -o pipefail
OBJ=$1; CRC=$2; LABEL=${3:-object}
[ -f "$OBJ" ] || { echo "neon: CAN'T READ $OBJ: no such file"; exit 2; }
DIS="$OBJ.dis.txt"
# GNU objdump on Linux, LLVM's objdump on macOS; both take -d and --no-show-raw-insn.
objdump -d --no-show-raw-insn "$OBJ" > "$DIS" 2>&1 || { echo "neon: CAN'T READ $OBJ: objdump failed"; sed -n 1,5p "$DIS"; exit 2; }
n=$(grep -cE '^[[:space:]]*[0-9a-f]+:' "$DIS" || true)
[ "$n" -gt 100 ] || { echo "neon: CAN'T READ $OBJ: only $n instruction lines"; exit 2; }
tbl=$(grep -cE '[[:space:]]tbl(\.[0-9]+b)?[[:space:]]' "$DIS" || true)
crc=$(grep -cE '[[:space:]]crc32cw[[:space:]]' "$DIS" || true)
ok=1
[ "$tbl" -gt 0 ] || ok=0
case "$CRC" in
  yes) [ "$crc" -gt 0 ] || ok=0 ;;
  no) [ "$crc" = 0 ] || ok=0 ;;
  *) echo "neon: usage: CRC must be yes or no"; exit 2 ;;
esac
msg="$LABEL: $n instructions, tbl $tbl, crc32cw $crc (wanted tbl > 0, crc32cw $([ "$CRC" = yes ] && echo '> 0' || echo '= 0'))"
if [ "$ok" = 1 ]; then echo "neon: OK, $msg"; exit 0; fi
echo "neon: FAIL, $msg"; exit 1
