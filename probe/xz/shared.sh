#!/bin/bash
# shared.sh: a shared library on liblzma, built in a module of its own that depends on xz, and a program
# run against it. xz r7 and r8 gave their probed libraries to liblzma through a dep that holds only
# flags, which cc_shared_library leaves out: Bazel 7.4.0 stops on it, and later ones build a library
# that lacks them, which shows only where the thread search finds libpthread (Rocky Linux 8).
#
# Two cc_shared_library targets, each with a test that links it through dynamic_deps and compresses in
# two threads: so_lzma is liblzma itself, so_wrap a library that uses liblzma, as the registry's kmod
# builds it. so_wrap names @xz//:lzma in exports_filter, for its test, which links liblzma too. Bazel
# matches that name against the library's own label, so the test fails its analysis where @xz//:lzma is
# an alias, as in xz r8 and r9. Neither library is built on the other: Bazel 7.4.0 fails on that for any
# module. so_plain is the control: a shared library without xz, which this toolchain must analyze first.
# - Each shared library's link must name xz's linkopts.flags, which shows a lost one on every system;
#   where WANT_LIBS has -lpthread, the library must also name libpthread.so.0 itself.
# - Both tests must build, pass, and name their shared library.
# On Windows liblzma is static only and exports nothing from a DLL, so there all is only analyzed, where
# 7.4.0 stopped. Under cl.exe and clang-cl their links must name no such file.
# Reads W, BZL, KIND, RUNNER_OS, WANT_LIBS and what toolchain.sh reads.
set -euo pipefail
D="$W/shared"
mkdir -p "$D"
cat > "$D/MODULE.bazel" <<M
module(name = "xz_probe_shared")

bazel_dep(name = "xz", version = "5.8.5")
bazel_dep(name = "rules_cc", version = "${RULES_CC_FORCE:-0.2.9}")
M
cat > "$D/BUILD.bazel" <<'B'
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_shared_library.bzl", "cc_shared_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")

cc_library(
    name = "plain",
    srcs = ["plain.c"],
)

cc_shared_library(
    name = "so_plain",
    deps = [":plain"],
)

cc_library(
    name = "wrap",
    srcs = ["wrap.c"],
    hdrs = ["wrap.h"],
    deps = ["@xz//:lzma"],
)

cc_shared_library(
    name = "so_lzma",
    deps = ["@xz//:lzma"],
)

cc_shared_library(
    name = "so_wrap",
    exports_filter = ["@xz//:lzma"],
    deps = [":wrap"],
)

cc_test(
    name = "on_so_lzma",
    size = "small",
    srcs = [
        "main.c",
        "wrap.c",
        "wrap.h",
    ],
    dynamic_deps = [":so_lzma"],
    deps = ["@xz//:lzma"],
)

cc_test(
    name = "on_so_wrap",
    size = "small",
    srcs = ["main.c"],
    dynamic_deps = [":so_wrap"],
    deps = [
        ":wrap",
        "@xz//:lzma",
    ],
)
B
echo 'int plain(void) { return 0; }' > "$D/plain.c"
echo 'int round_trip(void);' > "$D/wrap.h"
cat > "$D/wrap.c" <<'C'
#include "wrap.h"

#include <lzma.h>
#include <string.h>

/* 400000 bytes in blocks of 65536, compressed by two threads, then read back. */
int round_trip(void) {
    static uint8_t in[400000], xz[500000], out[sizeof(in)];
    lzma_stream s = LZMA_STREAM_INIT;
    lzma_mt mt;
    lzma_ret r;
    uint64_t memlimit = UINT64_MAX;
    size_t i, xz_len, in_pos = 0, out_len = 0;
    for (i = 0; i < sizeof(in); ++i)
        in[i] = (uint8_t)((i * i) >> 7);
    memset(&mt, 0, sizeof(mt));
    mt.threads = 2;
    mt.preset = 1;
    mt.check = LZMA_CHECK_CRC32;
    mt.block_size = 65536;
    if (lzma_stream_encoder_mt(&s, &mt) != LZMA_OK)
        return 1;
    s.next_in = in;
    s.avail_in = sizeof(in);
    s.next_out = xz;
    s.avail_out = sizeof(xz);
    while ((r = lzma_code(&s, LZMA_FINISH)) == LZMA_OK) {
    }
    xz_len = (size_t)s.total_out;
    lzma_end(&s);
    if (r != LZMA_STREAM_END)
        return 2;
    if (lzma_stream_buffer_decode(&memlimit, 0, NULL, xz, &in_pos, xz_len, out, &out_len, sizeof(out)) != LZMA_OK)
        return 3;
    return out_len == sizeof(in) && memcmp(in, out, sizeof(in)) == 0 ? 0 : 4;
}
C
cat > "$D/main.c" <<'C'
#include "wrap.h"

#include <lzma.h>

int main(void) { return lzma_version_number() == LZMA_VERSION ? round_trip() : 5; }
C
# The mingw kind's test role leaves the toolchain lines to a tree it reads xz from; there is none here.
if [ "$KIND" = mingw ]; then ROLE=consumer; else ROLE="test"; fi
bash "$W/probe/toolchain.sh" "$KIND" "$ROLE" "$D"
cd "$D"
bad=0
fail() { echo "::error::$1"; bad=1; }
say() { echo "$1"; echo "- $1" >> "$GITHUB_STEP_SUMMARY"; }

$BZL build --nobuild //:so_plain || { echo "::error::probe: a cc_shared_library without xz fails its analysis here"; exit 2; }
rc=0
$BZL build --nobuild //:so_lzma //:so_wrap //:on_so_lzma //:on_so_wrap 2>&1 | tee "$W/shared-analysis.txt" || rc=$?
if [ "$rc" != 0 ]; then
  say "cc_shared_library on @xz//:lzma, and a test on each: the analysis FAILS (exit $rc)"
  echo "::error::a cc_shared_library on @xz//:lzma, or a test on it, fails its analysis"; exit 1
fi
case "$KIND" in msvc|clang-cl) WANT=0 ;; *) WANT=1 ;; esac
LINKS=
for t in so_lzma so_wrap; do
  $BZL aquery --include_param_files --output=jsonproto "mnemonic('CppLink', //:$t)" > "$W/shared-$t-aquery.json"
  n="$(python3 -I "$W/probe/linkopts_on_link.py" "$W/shared-$t-aquery.json" | tr -d '\r')"
  LINKS="$LINKS $t $n,"
  [ "$n" = "$WANT" ] || fail "$t's link names $n files of probed libraries, expected $WANT"
done
if [ "$RUNNER_OS" = Windows ]; then
  say "cc_shared_library on @xz//:lzma, analyzed only; files of probed libraries on the links:${LINKS%,} (expected $WANT each)"
  exit $bad
fi

$BZL test --keep_going --nocache_test_results --test_output=errors //:on_so_lzma //:on_so_wrap 2>&1 | tee "$W/shared-test.txt" || rc=$?
p=$(grep -cE '^//:on_so_(lzma|wrap) +PASSED' "$W/shared-test.txt" || true)
if [ "$rc" != 0 ] || [ "$p" != 2 ]; then fail "programs on a cc_shared_library of @xz//:lzma: exit $rc, $p of 2 passed"; fi
needed() { if [ "$RUNNER_OS" = macOS ]; then otool -L "$1"; else readelf -d "$1" | grep NEEDED || true; fi; }
file_of() { $BZL cquery --output=files "$1" 2>/dev/null; }
if [ "$rc" = 0 ]; then
  for t in so_lzma so_wrap; do
    needed "$(file_of "//:on_$t")" > "$W/shared-on-$t-needed.txt"
    needed "$(file_of "//:$t")" > "$W/shared-$t-needed.txt"
    cat "$W/shared-on-$t-needed.txt" "$W/shared-$t-needed.txt"
    grep -F "lib$t." "$W/shared-on-$t-needed.txt" > /dev/null || fail "on_$t does not name lib$t"
    case " $WANT_LIBS " in
      *" -lpthread "*) grep -F 'libpthread.so.0' "$W/shared-$t-needed.txt" > /dev/null || fail "lib$t does not name libpthread.so.0" ;;
    esac
  done
fi
say "cc_shared_library on @xz//:lzma, a program run on each: exit $rc, $p of 2 passed; files of probed libraries on the links:${LINKS%,} (expected $WANT each)$([ $bad = 0 ] || echo '; NOT as expected')"
exit $bad
