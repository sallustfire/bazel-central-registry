#!/bin/bash
# two_linkopts.sh: a test that links liblzma beside another module's autoconf_linkopts. It must link and
# pass. Its link line must name both results, liblzma's own and the other module's, except under cl.exe
# and clang-cl: liblzma passes none there, so only the other module's is left. (Those two carry a result
# as an object, and before rules_cc_autoconf 0.33.0 two of them in one binary clashed.)
# Reads W, BZL, KIND, AUTOCONF_VERSION and what toolchain.sh reads.
set -euo pipefail
D="$W/two"
mkdir -p "$D"
cat > "$D/MODULE.bazel" <<M
module(name = "xz_probe_two_linkopts")

bazel_dep(name = "xz", version = "5.8.5")
bazel_dep(name = "rules_cc", version = "${RULES_CC_FORCE:-0.2.9}")
bazel_dep(name = "rules_cc_autoconf", version = "$AUTOCONF_VERSION")
M
cat > "$D/BUILD.bazel" <<'B'
load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@rules_cc_autoconf//autoconf:autoconf.bzl", "autoconf")
load("@rules_cc_autoconf//autoconf:autoconf_linkopts.bzl", "autoconf_linkopts")
load("@rules_cc_autoconf//autoconf:checks.bzl", "checks")

autoconf(
    name = "configure",
    checks = [
        checks.AC_SEARCH_LIBS(
            "cos",
            ["m"],
            subst = "PROBE_LIBS",
        ),
    ],
)

autoconf_linkopts(
    name = "linkopts",
    vars = ["PROBE_LIBS"],
    deps = [":configure"],
)

cc_test(
    name = "two_linkopts_test",
    size = "small",
    srcs = ["two_linkopts_test.c"],
    deps = [
        ":linkopts",
        "@xz//:lzma",
    ],
)
B
cat > "$D/two_linkopts_test.c" <<'C'
#include <lzma.h>
#include <string.h>

int main(void) {
    static const uint8_t in[] = "two autoconf_linkopts in one link";
    uint8_t xz[512], out[sizeof(in)];
    size_t xz_len = 0, in_pos = 0, out_len = 0;
    uint64_t memlimit = UINT64_MAX;
    if (lzma_version_number() != LZMA_VERSION)
        return 1;
    if (lzma_easy_buffer_encode(0, LZMA_CHECK_CRC64, NULL, in, sizeof(in), xz, &xz_len, sizeof(xz)) != LZMA_OK)
        return 2;
    if (lzma_stream_buffer_decode(&memlimit, 0, NULL, xz, &in_pos, xz_len, out, &out_len, sizeof(out)) != LZMA_OK)
        return 3;
    return out_len == sizeof(in) && memcmp(in, out, sizeof(in)) == 0 ? 0 : 4;
}
C
# The mingw kind's test role leaves the toolchain lines to a tree it reads xz from; there is none here.
if [ "$KIND" = mingw ]; then ROLE=consumer; else ROLE="test"; fi
bash "$W/probe/toolchain.sh" "$KIND" "$ROLE" "$D"
cd "$D"
rc=0
$BZL test --nocache_test_results --test_output=errors //:two_linkopts_test 2>&1 | tee "$W/two-linkopts.txt" || rc=$?
p=$(tr -d '\r' < "$W/two-linkopts.txt" | grep -cE '^//:two_linkopts_test +PASSED' || true)
$BZL aquery --include_param_files --output=jsonproto 'mnemonic("CppLink", //:two_linkopts_test)' > "$W/two-linkopts-aquery.json"
n="$(python3 -I "$W/probe/linkopts_on_link.py" "$W/two-linkopts-aquery.json" | tr -d '\r')"
case "$KIND" in msvc|clang-cl) WANT=1 ;; *) WANT=2 ;; esac
echo "- liblzma beside another autoconf_linkopts: exit $rc, $p of 1 test passed, $n results on the link line (expected $WANT)" >> "$GITHUB_STEP_SUMMARY"
if [ "$rc" != 0 ] || [ "$p" != 1 ]; then echo "::error::two_linkopts_test: exit $rc, $p of 1 passed"; exit 1; fi
[ "$n" = "$WANT" ] || { echo "::error::$n autoconf_linkopts results on the test's link line, expected $WANT"; exit 1; }
