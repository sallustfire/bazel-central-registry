#!/bin/bash
# graph.sh DIR ROOT
#
# netcdf-c 4.10.1's whole graph with Bazel's own MinGW-w64 GCC toolchain: a fresh consumer at DIR
# naming netcdf-c (and rules_cc 0.2.9 and platforms, as its test module does), resolved from the
# fork's registry at the netcdf-c draft's pinned commit (PIN_REGISTRY), builds a program that links
# netcdf-c, as its test module's consumer_test does, with --keep_going, so every compile that
# Bazel's absolute-path include check fails is listed, in every repository, not just the first.
# (A program, not the library alone: building a cc_library compiles only its own sources, so its
# dependencies' objects, zstd's among them, are compiled only for a link.) ROOT is "short" or
# "default", as in run.sh, or "long": an output root on RUNNER_TEMP like the short one, but long
# enough that the output base has 47 characters, or "junction": the short root's path, made a
# junction to a folder with a long name (below), or "len<N>": a plain folder on RUNNER_TEMP whose
# name is sized so the output base has exactly N characters (root, a slash, Bazel's 8-character name).
# Two known faults of the MinGW GCC rows that are not this one are worked around here only so the
# build gets further: GCC's folder is on PATH for rules_cc_autoconf's checks (the caller), and C++
# is compiled as C++17 for BoringSSL. Any other failure is printed, not hidden.
set -uo pipefail
D="$1"; ROOT="$2"
P="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$D"
cat > "$D/MODULE.bazel" <<EOF
module(name = "netcdf_mingw_graph_probe")

bazel_dep(name = "netcdf-c", version = "4.10.1")
bazel_dep(name = "rules_cc", version = "0.2.9")
EOF
cat > "$D/BUILD.bazel" <<'EOF'
load("@rules_cc//cc:cc_binary.bzl", "cc_binary")

cc_binary(
    name = "consumer",
    srcs = ["main.c"],
    deps = ["@netcdf-c"],
)
EOF
printf '#include <netcdf.h>\n#include <stdio.h>\nint main(void) { puts(nc_inq_libvers()); return 0; }\n' > "$D/main.c"
{
  echo "common --registry=${PIN_REGISTRY:?}/"
  echo "common --registry=https://bcr.bazel.build"
  echo "build --cxxopt=-std=gnu++17 --host_cxxopt=-std=gnu++17"
} > "$D/.bazelrc"
bash "$P/mingw_gcc.sh" wire "$D" "$PLATFORMS_VERSION" || exit 1
case "$ROOT" in
  short) BZL=(bazelisk --nosystem_rc --nohome_rc "--output_user_root=$(cygpath -m "$RUNNER_TEMP")/b") ;;
  default) BZL=(bazelisk --nosystem_rc --nohome_rc) ;;
  long) BZL=(bazelisk --nosystem_rc --nohome_rc "--output_user_root=$(cygpath -m "$RUNNER_TEMP")/mingw-gcc-bazel-output-root") ;;
  junction)
    # The short root's own path, but a junction to a folder with a long name: Bazel and every
    # action work with the short path, while a path that Windows resolves, as GCC's lrealpath()
    # does, comes out long, as it does from Bazel 9.0.0 on through the repository contents cache.
    R="$(cygpath -m "$RUNNER_TEMP")"
    LONG="$R/mingw-gcc-output-root-whose-resolved-path-is-longer-than-any-relative-header-path-gcc-builds-from-dotdot-includes"
    mkdir -p "$LONG"
    cmd.exe /c "mklink /J $(cygpath -w "$R/b") $(cygpath -w "$LONG")" | tr -d '\r' || exit 1
    BZL=(bazelisk --nosystem_rc --nohome_rc "--output_user_root=$R/b") ;;
  len[0-9]*)
    R="$(cygpath -m "$RUNNER_TEMP")"; N="${ROOT#len}"; K=$((N - ${#R} - 10))
    [ "$K" -ge 1 ] || { echo "graph.sh: $ROOT is too short for $R"; exit 2; }
    NAME="$(printf 'mingw-gcc-output-root-%0200d' 0)"; NAME="${NAME:0:K}"
    BZL=(bazelisk --nosystem_rc --nohome_rc "--output_user_root=$R/$NAME") ;;
  *) echo "graph.sh: ROOT '$ROOT'"; exit 2 ;;
esac
cd "$D" || exit 1
OB="$("${BZL[@]}" info output_base 2>/dev/null | tr -d '\r')"
echo "output_base: $OB (${#OB} characters)"
RB="$(cd "$OB" 2>/dev/null && pwd -P)"; echo "output_base resolved: $RB (${#RB} characters; by Git Bash's pwd -P)"
"${BZL[@]}" mod graph 2>/dev/null | tr -d '\r' | grep -E 'zstd@|libzip@|curl@|hdf5@' | sort -u
rc=0
"${BZL[@]}" build --keep_going //:consumer 2>&1 | tr -d '\r' > build.txt || rc=$?
grep -vE '^(Analyzing|Loading|Computing|\[[0-9,]+ / )' build.txt | tail -400
echo "build exit $rc"
echo "== Compiles that the absolute-path check failed, by repository"
grep -E '^ERROR: .*absolute path inclusion' build.txt | sed -E 's#^ERROR: .*/external/([^/]+)/.*#\1#' | sort | uniq -c || true
echo "absolute-path failures: $(grep -cE '^ERROR: .*absolute path inclusion' build.txt || true)"
echo "path-length failures (ar temporary file, process start): $(grep -cE 'could not create temporary file|WaitableProcess::Create' build.txt || true)"
echo "== Every other ERROR line"
grep -E '^ERROR: ' build.txt | grep -v 'absolute path inclusion' | cut -c1-300 || echo "(none)"
exit "$rc"
