#!/bin/bash
# targets.sh write | none | cpus | arms | wasi: the module's threading and unaligned-access settings
# for targets that no runner is, on Linux x86_64.
#
# write: a consumer of xz in $W/targets, with a platform for each target below. Its toolchain //any:cc
#   offers Bazel's own host toolchain (cross_cc.sh as CC) for every target platform.
# none: a target with no operating system (os:none), compiled by the host's GCC, whose C library has
#   everything the code asks for. The header must equal ./configure --disable-threads' (without
#   symbol versions, which are for Linux), liblzma must hold none of COND_THREADS' objects, and
#   upstream's C tests must do what they do after that configure: 14 pass, and the 4 with a case about
#   threads end as skipped (exit status 77, which Bazel counts as a failure). So does the draft's own
#   test_stream_encoder_mt_shared, one of those 4 on a shared liblzma. The programs must build.
# cpus: the header for 32-bit PowerPC, i386, 32-bit Arm and 64-bit RISC-V, rendered with Ubuntu's
#   cross GCC, against the one ./configure --host writes with that GCC.
# arms: which way each CPU's setting is decided, with the host's GCC. Always on: i386, x86_32, ppc,
#   ppc32, ppc64le. By the compile check: every 32-bit Arm and RISC-V value, off with this GCC and on
#   once -D__riscv_misaligned_fast (one of the macros that the check reads) is given. Always off: s390x.
# wasi: liblzma and a program that uses it, for WebAssembly's WASI with the llvm module's hermetic
#   clang and wasi-libc, in $W/wasi. The header must name no threading API, liblzma must hold none of
#   COND_THREADS' objects, and the program must run its round trip under Node's WASI.
# Reads W, BZL, KIND (gnu), PIN_REGISTRY and what toolchain.sh reads.
set -euo pipefail
CHECKED="aarch32 armv6-m armv7 armv7-m armv7e-m armv7e-mf armv7k armv8-m cortex-r52 riscv32 riscv64"
ALWAYS="i386 x86_32 ppc ppc32 ppc64le"
NEVER="s390x"
THREAD_OBJECTS='hardware_cputhreads|outqueue|stream_decoder_mt|stream_encoder_mt|tuklib_cpucores'
D="$W/targets"
export CC="$W/probe/cross_cc.sh"
bz() { (cd "$D" && $BZL "$@"); }
on() { echo "--platforms=//any:$1 --extra_toolchains=//any:cc"; }
say() { echo "$1"; echo "- $1" >> "$GITHUB_STEP_SUMMARY"; }
stock() { # DIR CONFIGURE_ARGS...
  local d="$W/stock-$1"; shift
  mkdir -p "$d"; tar -xzf "$W/xz-5.8.5.tar.gz" -C "$d" --strip-components=1
  (cd "$d" && env -u CC ./configure "$@" > configure.txt 2>&1) || { tail -40 "$d/configure.txt"; echo "::error::./configure $* failed"; exit 1; }
}
header() { # OUT BAZEL_ARGS...
  local out="$1" h; shift
  bz build "$@" @xz//:config_h > "$W/build-$out.txt" 2>&1 || { tail -40 "$W/build-$out.txt"; echo "::error::config.h for $out does not build"; exit 1; }
  h="$(bz cquery --output=files "$@" @xz//:config_h 2>/dev/null)"
  rm -f "$W/config-$out.h"; cat "$D/$h" > "$W/config-$out.h"
}
fast() { if grep -qE '^#define TUKLIB_FAST_UNALIGNED_ACCESS 1$' "$1"; then echo yes; else echo no; fi; }
no_threads() { # HEADER ARCHIVE WHAT
  local t o
  t="$(grep -E '^#define MYTHREAD_' "$1" || true)"
  [ -z "$t" ] || { echo "::error::$3: config.h has $t"; exit 1; }
  o="$(ar t "$2")"
  echo "$o" | grep -q 'stream_encoder' || { echo "::error::probe: $2 lists no stream_encoder object"; exit 2; }
  if echo "$o" | grep -E "$THREAD_OBJECTS"; then echo "::error::$3: liblzma holds threading objects"; exit 1; fi
}

case "${1:-}" in
  write)
    [ "$KIND" = gnu ] && [ "$(uname -m)" = x86_64 ] || { echo "::error::probe: targets.sh is for Linux x86_64"; exit 2; }
    chmod +x "$CC"
    mkdir -p "$D/any"
    cat > "$D/MODULE.bazel" <<'M'
module(name = "xz_probe_targets")

bazel_dep(name = "xz", version = "5.8.5")
bazel_dep(name = "platforms", version = "1.0.0")
bazel_dep(name = "rules_cc", version = "0.2.9")

cc_configure = use_extension("@rules_cc//cc:extensions.bzl", "cc_configure_extension")
use_repo(cc_configure, "local_config_cc")
M
    : > "$D/BUILD.bazel"
    {
      cat <<'B'
# The host's toolchain, for every target platform.
toolchain(
    name = "cc",
    exec_compatible_with = [
        "@platforms//cpu:x86_64",
        "@platforms//os:linux",
    ],
    toolchain = "@local_config_cc//:cc-compiler-k8",
    toolchain_type = "@bazel_tools//tools/cpp:toolchain_type",
)

platform(
    name = "none",
    constraint_values = [
        "@platforms//cpu:x86_64",
        "@platforms//os:none",
    ],
)
B
      for c in $CHECKED $ALWAYS $NEVER; do
        printf '\nplatform(\n    name = "%s",\n    constraint_values = [\n        "@platforms//cpu:%s",\n        "@platforms//os:linux",\n    ],\n)\n' "$c" "$c"
      done
    } > "$D/any/BUILD.bazel"
    bash "$W/probe/toolchain.sh" "$KIND" consumer "$D"
    ;;

  none)
    # shellcheck disable=SC2046 # on() gives two flags.
    header none $(on none)
    stock none --disable-threads --disable-symbol-versions
    rc=0; python3 -I "$W/probe/config_diff.py" "$W/config-none.h" "$W/stock-none/config.h" | tee "$W/header-none.txt" || rc=$?
    say "os:none: header against ./configure --disable-threads: $(sed -n '$p' "$W/header-none.txt")"
    [ "$rc" = 0 ] || exit 1
    # shellcheck disable=SC2046
    bz build $(on none) @xz//:lzma @xz//:xz @xz//:xzdec @xz//:lzmadec @xz//:lzmainfo
    # shellcheck disable=SC2046
    A="$(bz cquery --output=files $(on none) @xz//:lzma 2>/dev/null | grep '\.a$')"
    no_threads "$W/config-none.h" "$D/$A" "os:none"
    rc=0
    # shellcheck disable=SC2046
    T="$(bz query 'kind(cc_test, @xz//tests:all)' 2>/dev/null | tr '\n' ' ')"
    # shellcheck disable=SC2046,SC2086 # T is a list of labels.
    bz test --keep_going --enable_runfiles --nocache_test_results $(on none) $T > "$W/tests-none.txt" 2>&1 || rc=$?
    n=$(grep -cE '//tests:test_[a-z0-9_]+ +PASSED' "$W/tests-none.txt" || true)
    FAILED="$(sed -nE 's#^.*//tests:(test_[a-z0-9_]+) +FAILED .*#\1#p' "$W/tests-none.txt" | sort | tr '\n' ' ' | sed 's/ $//')"
    for t in $FAILED; do
      # The path that the test summary prints below each failed test.
      l="$(sed -nE "s#^ +(/.*/tests/$t/test\\.log)\$#\\1#p" "$W/tests-none.txt" | sed -n 1p)"
      [ -f "$l" ] || { echo "::error::probe: no log of $t"; exit 2; }
      echo "== $t"; grep -E '^(PASS|SKIP|FAIL|ERROR|# )' "$l" || true
      if ! grep -qE '^SKIP: .*(Threading|encoder support)' "$l" || grep -qE '^(FAIL|ERROR)|^# (FAIL|ERROR): +[1-9]' "$l"; then
        cat "$l"; echo "::error::os:none: $t failed, not only skipped"; exit 1
      fi
    done
    say "os:none: :lzma and the programs build, liblzma without threads; $n of 19 C tests passed (exit $rc), skipped for want of threads: ${FAILED:-none}"
    [ "$n" = 14 ] && [ "$FAILED" = "test_check test_hardware test_memlimit test_stream_encoder_mt test_stream_encoder_mt_shared" ] \
      || { tail -40 "$W/tests-none.txt"; echo "::error::os:none: $n of 14 passed, skipped: $FAILED"; exit 1; }
    ;;

  cpus)
    bad=0
    while read -r cpu triplet want; do
      # shellcheck disable=SC2046
      header "$cpu" $(on "$cpu") "--copt=-DXZ_PROBE_CROSS=$triplet" "--linkopt=-DXZ_PROBE_CROSS=$triplet"
      stock "$cpu" "--host=$triplet"
      rc=0; python3 -I "$W/probe/config_diff.py" "$W/config-$cpu.h" "$W/stock-$cpu/config.h" --cc "$triplet-gcc" > "$W/header-$cpu.txt" || rc=$?
      cat "$W/header-$cpu.txt"
      R="$(sed -n '$p' "$W/header-$cpu.txt")"
      # configure turns the 32-bit x86 assembler CRC on; the module builds the C one, by design.
      if [ "$cpu" = i386 ] && [ "$(grep '^DIFF ' "$W/header-$cpu.txt")" = "DIFF HAVE_CRC_X86_ASM: rendering undefined, expected defined as '1'" ]; then
        rc=0; R="equal but for HAVE_CRC_X86_ASM, the assembler CRC that the module leaves out"
      fi
      U="$(fast "$W/config-$cpu.h")"; S="$(fast "$W/stock-$cpu/config.h")"
      say "$cpu ($triplet-gcc): header against ./configure --host: $R; fast unaligned access $U, configure's $S"
      if [ "$rc" != 0 ] || [ "$U" != "$want" ] || [ "$S" != "$want" ]; then echo "::error::$cpu: exit $rc, unaligned $U, configure's $S, expected $want"; bad=1; fi
    done <<'T'
ppc32 powerpc-linux-gnu yes
i386 i686-linux-gnu yes
armv7 arm-linux-gnueabihf yes
riscv64 riscv64-linux-gnu no
T
    exit $bad
    ;;

  arms)
    bad=0; SEEN=
    for cpu in $CHECKED $ALWAYS $NEVER; do
      # shellcheck disable=SC2046
      header "arm-$cpu" $(on "$cpu"); a="$(fast "$W/config-arm-$cpu.h")"
      # shellcheck disable=SC2046
      header "arm-$cpu" $(on "$cpu") --copt=-D__riscv_misaligned_fast; b="$(fast "$W/config-arm-$cpu.h")"
      case "$a $b" in "yes yes") how=always ;; "no yes") how=checked ;; "no no") how=never ;; *) how="odd" ;; esac
      case " $CHECKED " in *" $cpu "*) want=checked ;; *) case " $ALWAYS " in *" $cpu "*) want=always ;; *) want=never ;; esac ;; esac
      echo "$cpu: $how (expected $want)"
      SEEN="$SEEN $cpu $how,"
      [ "$how" = "$want" ] || { echo "::error::$cpu: fast unaligned access is $how, expected $want"; bad=1; }
    done
    say "Fast unaligned access by CPU:${SEEN%,}: $([ $bad = 0 ] && echo 'as expected' || echo 'NOT as expected')"
    exit $bad
    ;;

  wasi)
    D="$W/wasi"; unset CC
    mkdir -p "$D"
    {
      printf 'module(name = "xz_probe_wasi")\n\nbazel_dep(name = "xz", version = "5.8.5")\nbazel_dep(name = "rules_cc", version = "0.2.9")\n'
      printf 'bazel_dep(name = "%s", version = "%s")\n\n' "${LLVM_MODULE%@*}" "${LLVM_MODULE#*@}"
      cat <<'M'
toolchain = use_extension("@llvm//extensions:toolchain.bzl", "toolchain")
toolchain.exec(
    arch = "x86_64",
    os = "linux",
)
toolchain.target(
    arch = "wasm32",
    os = "wasi",
)
use_repo(toolchain, "llvm_toolchains")

register_toolchains("@llvm_toolchains//:all")
M
    } > "$D/MODULE.bazel"
    cat > "$D/BUILD.bazel" <<'B'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

cc_binary(
    name = "round_trip",
    srcs = ["round_trip_test.c"],
    deps = ["@xz//:lzma"],
)
B
    cp "$W/entry/overlay/bcr_test/round_trip_test.c" "$D/"
    bash "$W/probe/toolchain.sh" "$KIND" consumer "$D"
    P=(--platforms=@llvm//platforms:wasi_wasm32)
    bz build "${P[@]}" @xz//:lzma @xz//:config_h //:round_trip
    A="$(bz cquery "${P[@]}" --output=files @xz//:lzma 2>/dev/null | grep '\.a$')"
    H="$(bz cquery "${P[@]}" --output=files @xz//:config_h 2>/dev/null)"
    rm -f "$W/config-wasi.h"; cat "$D/$H" > "$W/config-wasi.h"
    no_threads "$W/config-wasi.h" "$D/$A" "WASI"
    B="$(bz cquery "${P[@]}" --output=files //:round_trip 2>/dev/null)"
    head -c 4 "$D/$B" | od -An -tx1 | grep -q '00 61 73 6d' || { echo "::error::$B is not a WebAssembly module"; exit 1; }
    cat > "$W/run_wasi.mjs" <<'J'
import { readFile } from "node:fs/promises";
import { WASI } from "node:wasi";
const wasi = new WASI({ version: "preview1", args: ["round_trip"], returnOnExit: true });
const module = await WebAssembly.compile(await readFile(process.argv[2]));
const instance = await WebAssembly.instantiate(module, wasi.getImportObject());
process.exit(wasi.start(instance));
J
    rc=0; node --no-warnings "$W/run_wasi.mjs" "$D/$B" || rc=$?
    say "WASI (wasm32, $LLVM_MODULE): :lzma builds without threads; bcr_test's round trip under Node $(node --version): exit $rc"
    [ "$rc" = 0 ] || { echo "::error::WASI: the round trip exits $rc"; exit 1; }
    ;;
  *) echo "usage: targets.sh write | none | cpus | arms | wasi"; exit 2 ;;
esac
