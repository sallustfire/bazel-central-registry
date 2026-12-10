#!/bin/bash
# script-tests.sh FROM TESTLOGS STOCK OUT: after bazel test @htscodecs//..., checks the six sh_tests
# that run upstream's test scripts, from their test.log files under TESTLOGS (bazel info
# bazel-testlogs). Each must end in the driver's line naming its case count and FROM, where the
# driver found its files ("tree" or "manifest": the runfiles tree, or the runfiles manifest alone),
# and each script's output, CRs dropped, must equal its part of STOCK (stock-scripts.out, the same
# scripts against a stock Linux build). OUT is a scratch directory. Exits 1 on any difference.
set -u
from="$1"; tl="$2"; stock="$3"; out="$4"
mkdir -p "$out"
fail=0
dashes='-----------------------------------------------------------------------------'
for t in entropy rans4x8 rans4x16 arith tok3 fqzcomp; do
    case "$t" in
        entropy) n=100 ;; rans4x8) n=8 ;; rans4x16) n=38 ;; arith) n=33 ;; tok3) n=110 ;; fqzcomp) n=16 ;;
    esac
    log="$(ls "$tl/external/htscodecs+/tests/${t}_test/test.log" "$tl/external/htscodecs~/tests/${t}_test/test.log" 2>/dev/null | head -1 || true)"
    if [ -z "$log" ]; then
        echo "::error::no test.log for ${t}_test under $tl"; fail=1; continue
    fi
    tr -d '\r' < "$log" > "$out/$t.log"
    want="upstream_driver.sh: $t.test: $n cases, files from the runfiles $from"
    if ! grep -qxF -- "$want" "$out/$t.log"; then
        echo "::error::${t}_test: its log lacks the line '$want'; its last lines:"; tail -5 "$out/$t.log"; fail=1
    fi
    # The script's output: what follows Bazel's header (a line of dashes), less the driver's lines.
    if grep -qxF -- "$dashes" "$out/$t.log"; then
        sed "1,/^$dashes\$/d" "$out/$t.log"
    else
        cat "$out/$t.log"
    fi | grep -v '^upstream_driver\.sh: ' > "$out/$t.got" || true
    awk -v s="$t.test" '$1 == "SCRIPT" { if ($2 == s) { found = 1; exit } buf = ""; next } { buf = buf $0 "\n" }
        END { if (found) printf "%s", buf; else exit 1 }' "$stock" > "$out/$t.want" \
        || { echo "::error::$t.test is not in $stock"; fail=1; continue; }
    if cmp -s "$out/$t.want" "$out/$t.got"; then
        echo "$t.test: $n cases, files from the runfiles $from; output equals the stock build's ($(wc -l < "$out/$t.got") lines)"
    else
        echo "::error::${t}_test: output differs from the stock build's (< stock, > Bazel):"
        diff "$out/$t.want" "$out/$t.got" | head -20; fail=1
    fi
done
exit "$fail"
