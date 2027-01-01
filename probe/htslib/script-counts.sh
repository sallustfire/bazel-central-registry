#!/bin/bash
# script-counts.sh TESTLOGS ROW: what each of upstream's script tests ran, read from its test.log,
# against what upstream's own `make check` prints for htslib 1.25 (Linux x86_64, same counts on
# Bazel 8.0.0 and 9.3.3 locally). A script test can pass while it runs fewer cases than upstream's
# (a skipped input, a missing tool that a script treats as a skip), so the counts are checked too.
#
#   TESTLOGS  bazel-testlogs/external/htslib+ (or htslib~)
#   ROW       defaults: every script test runs; no-libcurl: test_hfile_libcurl doesn't (MinGW rows,
#             built with --@htslib//:libcurl=false); flags-off: test_pl, the arith and tok3 scripts
#             and test_hfile_libcurl don't (every flag false).
#
# Prints one line per test and fails when a count differs. Bash 3.2 and the BSD tools are enough.
set -u
TL="$1"; ROW="$2"
rc=0
bad() { echo "::error::$*"; rc=1; }
log() { tr -d '\r' < "$TL/$1/test.log"; }
have() { [ -f "$TL/$1/test.log" ]; }
for spec in faidx_suite:25 sam_filter_suite:18 tabix_suite:43 mpileup_suite:23 fastq_suite:43 base_mods_suite:17 tlen_suite:30; do
    t="${spec%%:*}"; want="${spec#*:}"
    if ! have "test/$t"; then bad "$t: no test.log"; continue; fi
    e="$(log "test/$t" | sed -n 's/^Expected   passes: *//p' | tail -1)"
    up="$(log "test/$t" | sed -n 's/^Unexpected passes: *//p' | tail -1)"
    uf="$(log "test/$t" | sed -n 's/^Unexpected failures: *//p' | tail -1)"
    echo "$t: expected passes ${e:-none}, unexpected passes ${up:-none}, unexpected failures ${uf:-none} (upstream: $want, 0, 0)"
    [ "$e" = "$want" ] && [ "$up" = 0 ] && [ "$uf" = 0 ] || bad "$t: expected passes ${e:-none}, unexpected ${up:-none}/${uf:-none}; upstream's make check gives $want, 0, 0"
done
if [ "$ROW" = flags-off ]; then
    if have test/test_pl; then bad "test_pl ran with bzip2 off"; else echo "test_pl: not run (bzip2 off), as expected"; fi
else
    if ! have test/test_pl; then bad "test_pl: no test.log"
    else
        tot="$(log test/test_pl | sed -n 's/^ *total *\.\. *//p' | tail -1)"
        pas="$(log test/test_pl | sed -n 's/^ *passed *\.\. *//p' | tail -1)"
        fai="$(log test/test_pl | sed -n 's/^ *failed *\.\. *//p' | tail -1)"
        skips="$(log test/test_pl | grep -E '^[A-Za-z_0-9]+: \.\. skipping' | sed 's/:.*//' | tr '\n' ' ')"
        echo "test_pl: total ${tot:-none}, passed ${pas:-none}, failed ${fai:-none}; skipped: ${skips:-none} (upstream: 363, 363, 0; skipped: test_plugin_loading)"
        [ "$tot" = 363 ] && [ "$pas" = 363 ] && [ "$fai" = 0 ] || bad "test_pl: total ${tot:-none}, passed ${pas:-none}, failed ${fai:-none}; upstream's make check gives 363, 363, 0"
        [ "$skips" = "test_plugin_loading " ] || bad "test_pl skipped '${skips}', where upstream skips only test_plugin_loading"
    fi
fi
for spec in rans4x8:8 rans4x16:36 arith:33 tok3:110 fqzcomp:16; do
    t="${spec%%:*}"; want="${spec#*:}"
    if [ "$ROW" = flags-off ] && { [ "$t" = arith ] || [ "$t" = tok3 ]; }; then
        if have "htscodecs/tests/test_htscodecs_$t"; then bad "test_htscodecs_$t ran with bzip2 off"; else echo "test_htscodecs_$t: not run (bzip2 off), as expected"; fi
        continue
    fi
    if ! have "htscodecs/tests/test_htscodecs_$t"; then bad "test_htscodecs_$t: no test.log"; continue; fi
    n="$(log "htscodecs/tests/test_htscodecs_$t" | grep -c '^Testing ' || true)"
    echo "test_htscodecs_$t: $n \"Testing\" lines (upstream with htscodecs' fqzcomp.test fix: $want)"
    [ "$n" = "$want" ] || bad "test_htscodecs_$t: $n \"Testing\" lines, where upstream's script runs $want cases"
done
if [ "$ROW" = defaults ]; then
    if ! have test/test_hfile_libcurl; then bad "test_hfile_libcurl: no test.log"
    else
        p="$(log test/test_hfile_libcurl | grep -c 'PASS:' || true)"
        f="$(log test/test_hfile_libcurl | grep -c 'FAIL' || true)"
        echo "test_hfile_libcurl: $p PASS lines, $f FAIL lines (upstream: 8, 0)"
        [ "$p" = 8 ] && [ "$f" = 0 ] || bad "test_hfile_libcurl: $p PASS and $f FAIL lines; upstream's gives 8 and 0"
    fi
else
    if have test/test_hfile_libcurl; then bad "test_hfile_libcurl ran with libcurl off"; else echo "test_hfile_libcurl: not run (libcurl off), as expected"; fi
fi
exit $rc
