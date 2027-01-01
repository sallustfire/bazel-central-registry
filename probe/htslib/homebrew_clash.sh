#!/bin/bash
# homebrew_clash.sh WORK_DIR FLAG...: does this Mac show the fault that the presubmit's flag is for?
#
# Compiles one file that includes <openssl/evp.h> with BoringSSL as its dependency, in a module of its
# own: once plainly, which has to find Homebrew's header instead, and once with FLAG..., which has to
# find BoringSSL's. Otherwise a green row would say nothing about the flag. Run from the registry
# checkout under test, with USE_BAZEL_VERSION set. Keeps to macOS's Bash 3.2.
set -u
registry="$PWD"; work="$1"; shift
mkdir -p "$work" && cd "$work" || exit 1
{
    echo 'bazel_dep(name = "htslib", version = "1.25")'
    # htslib's own floors for both, so that the versions are the ones its tests build.
    grep -E '^bazel_dep\(name = "(boringssl|rules_cc)"' "$registry/modules/htslib/1.25/MODULE.bazel"
} > MODULE.bazel
cat > BUILD.bazel <<'B'
load("@rules_cc//cc:cc_library.bzl", "cc_library")

cc_library(
    name = "which_openssl",
    srcs = ["which_openssl.c"],
    deps = ["@boringssl//:crypto"],
)
B
cat > which_openssl.c <<'C'
#include <openssl/evp.h>
#ifndef OPENSSL_IS_BORINGSSL
#error "<openssl/evp.h> is not BoringSSL's"
#endif
C
# A library's own compile only: BoringSSL itself isn't built.
compile() {
    bazel build "--registry=file://$registry" --lockfile_mode=off --color=no --curses=no \
        --verbose_failures "$@" //:which_openssl 2>&1
}
say() { echo "$*"; if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "- $*" >> "$GITHUB_STEP_SUMMARY"; fi; }

echo "The compiler's search order, with $work given as -isystem:"
cc -isystem "$work" -x c -E -v /dev/null 2>&1 | sed -n '/search starts here:/,/End of search list/p'
ls -ld /usr/local/include/openssl /usr/local/include/openssl/evp.h

compile > plain.log; plain=$?
cat plain.log
# Blocked paths aren't part of an action's key: only a clean build compiles the file again.
bazel clean > /dev/null 2>&1
compile "$@" > flag.log; flag=$?
cat flag.log

rc=0
if [ "$plain" != 0 ] && grep -q "error: .*<openssl/evp.h> is not BoringSSL's" plain.log; then
    say "Without \`$*\`, \`<openssl/evp.h>\` is Homebrew's on this Mac, not BoringSSL's."
else
    say "**This Mac doesn't show the clash** (plain compile: exit $plain), so the row can't show that the flag works."
    echo "::error::the plain compile should have found Homebrew's <openssl/evp.h>, and ended with exit $plain"
    rc=1
fi
if [ "$flag" = 0 ]; then
    say "With it, the header is BoringSSL's."
else
    say "**With it, the compile still fails**, exit $flag."
    echo "::error::the compile fails with $* too"
    rc=1
fi
exit $rc
