#!/bin/bash
# measure_cause.sh UNFIXED_REGISTRY PATCH WORK_DIR [FLAG...]: why does test_hfile_libcurl time out?
#
# Times, on this machine and with the Bazel that USE_BAZEL_VERSION names:
# - the server's start and the name lookup in it, with each Python, outside Bazel (time_lookup.py)
# - the same in a test, so inside Bazel's sandbox, with the PATH that Bazel gives a test
# - the whole test as it was before the fix, with a time limit that lets it finish, as this Bazel runs
#   it and with --incompatible_strict_action_env, which gives it the fixed PATH that Bazel 9 does.
#
# UNFIXED_REGISTRY is the registry without the fix, PATCH the fix to the server, and FLAG... what the
# presubmit gives Bazel here. It only reports: nothing that it finds makes it fail. Keeps to Bash 3.2.
set -u
probe="$(cd "$(dirname "$0")" && pwd)"
registry="$1"; patch="$2"; work="$3"; shift 3
mkdir -p "$work/ws" && cd "$work/ws" || exit 1
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
say() { echo "$*" | tee -a "$summary"; }

{
    echo 'bazel_dep(name = "htslib", version = "1.25")'
    grep -E '^bazel_dep\(name = "rules_shell"' "$registry/modules/htslib/1.25/MODULE.bazel"
} > MODULE.bazel
cat > BUILD.bazel <<'B'
load("@rules_shell//shell:sh_test.bzl", "sh_test")

sh_test(
    name = "in_a_test",
    size = "enormous",
    srcs = ["in_a_test.sh"],
)
B
printf '#!/bin/bash\nexec "$@"\n' > in_a_test.sh
chmod +x in_a_test.sh

# run_test LABEL FLAG...: runs one test, for at most 30 minutes, and leaves its log in test.log.
run_test() {
    local label="$1" path; shift
    path="$(echo "$label" | sed 's,^@htslib//,external/htslib+/,; s,^//:,,; s,:,/,')"
    rm -f "$work/test.log"
    bazel test "--registry=file://$registry" --lockfile_mode=off --color=no --curses=no \
        --nocache_test_results --test_timeout=1800 "$@" "$label" > "$work/bazel.log" 2>&1
    echo "bazel test $* $label: exit $?"
    grep -E 'ERROR|error:|^Executed' "$work/bazel.log"
    cp "bazel-testlogs/$path/test.log" "$work/test.log" 2> /dev/null || tail -n 40 "$work/bazel.log"
}

# Everything is built first, so that no compiler runs beside the clock.
bazel build "--registry=file://$registry" --lockfile_mode=off --color=no --curses=no "$@" \
    //:in_a_test @htslib//test:test_hfile_libcurl > "$work/build.log" 2>&1 || tail -n 40 "$work/build.log"
server="$(bazel info "--registry=file://$registry" --lockfile_mode=off output_base 2> /dev/null)/external/htslib+/test/mock_http_server.py"
mkdir -p "$work/upstream/test" "$work/fixed/test"
cp "$server" "$work/upstream/test/" && cp "$server" "$work/fixed/test/" && patch -d "$work/fixed" -p1 < "$patch"
servers="$work/upstream/test/mock_http_server.py $work/fixed/test/mock_http_server.py"

say ""
say "#### Why the test timed out: times in seconds, one thing at a time"
say ""
python3 "$probe/time_lookup.py" "Outside Bazel" $servers 2>&1 | tee -a "$summary"

for strict in no yes; do
    flag=; how="as it is"
    [ $strict = no ] || { flag=--incompatible_strict_action_env; how="with $flag"; }
    say ""
    if [ $strict = no ]; then
        run_test //:in_a_test "$@" "--test_arg=$(command -v python3)" "--test_arg=$probe/time_lookup.py" \
            "--test_arg=In a test" $(printf -- '--test_arg=%s ' $servers)
        grep '^|' "$work/test.log" | tee -a "$summary"
        say ""
    fi
    run_test //:in_a_test "$@" $flag --test_arg=/bin/sh --test_arg=-c '--test_arg=echo "python3: $(command -v python3), $(python3 -V)"'
    python="$(sed -n 's/^python3: //p' "$work/test.log")"
    run_test @htslib//test:test_hfile_libcurl "$@" $flag
    line="$(grep -E '^@htslib//test:test_hfile_libcurl' "$work/bazel.log" | tr -s ' ' | cut -d' ' -f2-)"
    cases="$(grep -c 'PASS:' "$work/test.log" 2> /dev/null)"
    say "- **The test before the fix, $(bazel --version), $how:** ${line:-no result}, ${cases:-0} of 8 cases passed. Its \`python3\` is ${python:-unknown}."
done
bazel shutdown
exit 0
