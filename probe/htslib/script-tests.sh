#!/bin/bash
# script-tests.sh FROM TESTLOGS STOCK OUT: after bazel test of htslib's eight script tests, checks
# their test.log files under TESTLOGS (bazel info bazel-testlogs). Each log must hold the driver's
# line naming FROM, where it found its files ("tree" or "manifest": the runfiles tree, or the
# runfiles manifest alone), and its lines naming the cmp and diff the scripts run, which are printed
# here. The seven .tst suites' output, CRs dropped, must equal their part of STOCK
# (stock-scripts.out, the same scripts against a stock Linux build of the release, without libcurl
# or plugins). test.pl's summary must read 363 total, 363 passed and 0 failed, with
# test_plugin_loading its one skipped case, as in that stock build. OUT is a scratch directory.
# Exits 1 on any difference.
set -u
from="$1"; tl="$2"; stock="$3"; out="$4"
mkdir -p "$out"
fail=0
dashes='-----------------------------------------------------------------------------'
for t in faidx_tst filter_tst tabix_tst mpileup_tst fastq_tst base_mods_tst tlen_tst test_pl; do
    log="$(ls "$tl/external/htslib+/test/$t/test.log" "$tl/external/htslib~/test/$t/test.log" 2>/dev/null | head -1 || true)"
    if [ -z "$log" ]; then
        echo "::error::no test.log for $t under $tl"; fail=1; continue
    fi
    tr -d '\r' < "$log" > "$out/$t.log"
    want="upstream_driver.sh: files from the runfiles $from"
    if ! grep -qxF -- "$want" "$out/$t.log"; then
        echo "::error::$t: its log lacks the line '$want'; its last lines:"; tail -5 "$out/$t.log"; fail=1
    fi
    tools="$(grep -E '^upstream_driver\.sh: (cmp|diff) is ' "$out/$t.log" | sed 's/^upstream_driver\.sh: //' | tr '\n' ';' || true)"
    # The script's output: what follows Bazel's header (a line of dashes), less the driver's lines.
    if grep -qxF -- "$dashes" "$out/$t.log"; then
        sed "1,/^$dashes\$/d" "$out/$t.log"
    else
        cat "$out/$t.log"
    fi | grep -v '^upstream_driver\.sh: ' > "$out/$t.got" || true
    if [ "$t" = test_pl ]; then
        got="$(grep -E '^ +(total|passed|failed) +\.\. ' "$out/$t.got" | tr -s ' ' | tr '\n' ';')"
        skips="$(grep -E '\.\. skipping$' "$out/$t.got" | tr '\n' ';' || true)"
        if [ "$got" = " total .. 363; passed .. 363; failed .. 0;" ] \
            && [ "$skips" = "test_plugin_loading: .. skipping;" ]; then
            echo "$t: 363 of 363 passed, test_plugin_loading skipped, as in the stock build; files from the runfiles $from; $tools"
        else
            echo "::error::$t: summary '$got', skipped '$skips'; the stock build gives 363 of 363 passed, test_plugin_loading skipped"
            grep -B3 -A12 -E 'The outputs differ|Non-zero status|^\.\. failed' "$out/$t.got" | head -80
            fail=1
        fi
        continue
    fi
    awk -v s="$t" '$1 == "SCRIPT" { if ($2 == s) { found = 1; exit } buf = ""; next } { buf = buf $0 "\n" }
        END { if (found) printf "%s", buf; else exit 1 }' "$stock" > "$out/$t.want" \
        || { echo "::error::$t is not in $stock"; fail=1; continue; }
    if cmp -s "$out/$t.want" "$out/$t.got"; then
        echo "$t: $(grep -E '^Expected +passes:' "$out/$t.got" | tr -s ' '), output equals the stock build's ($(wc -l < "$out/$t.got") lines); files from the runfiles $from; $tools"
    else
        echo "::error::$t: output differs from the stock build's (< stock, > Bazel):"
        diff "$out/$t.want" "$out/$t.got" | head -40; fail=1
    fi
done
exit "$fail"
