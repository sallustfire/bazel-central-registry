"""test_results.py TESTS LOG [--count N] [--ran NAME...] [--skipped NAME...]: what became of every test.

The HDF5 probe's (ci-probe/hdf5-2.3.1-r1), with --count and --ran added and its --left-out dropped.

TESTS is `bazel query` output, every test target of the packages a run was asked for. LOG is the
output of that `bazel test --test_summary=detailed`. NAMEs are labels without the repository, such as
//nc_test4:nc_test4_tst_h_maxname.
Bazel passes a run whose tests were skipped as incompatible with the platform, so the exit status
alone would let a test drop out of a row unseen. This fails unless every test in TESTS
- PASSED, at the first try, in this run;
- or is named under --skipped, and was SKIPPED.
TESTS comes from the module itself, so a test that the module lost would be missing from both inputs:
--count says how many there must be, and --ran names tests that must be there and have PASSED. A name
that is not in TESTS, and a result of a test that is not in TESTS, fail too. Prints each test that is
not as it should be, then one line that starts "tests: OK" or "tests: FAIL". Exit 0 or 1; 2 when an
input can't be read or TESTS names no test.
"""
import re
import sys

LABEL = re.compile(r"^@*[^\s/]*(//[^\s:]*:\S+)$")
RESULT = re.compile(r"^@*[^\s/]*(//[^\s:]*:\S+)\s+(\(cached\) )?"
                    r"(PASSED|FAILED|SKIPPED|FLAKY|TIMEOUT|INCOMPLETE|NO STATUS|REMOTE FAILURE|BLAZE HALTED)\b(.*)$")


def lines(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return [line.strip() for line in f.read().replace("\r", "").split("\n")]


def main(argv):
    lists = {"--count": [], "--ran": [], "--skipped": []}
    at, files = None, []
    for a in argv:
        if a in lists:
            at = lists[a]
        else:
            (files if at is None else at).append(a)
    if len(files) != 2 or len(lists["--count"]) > 1 or not all(n.isdigit() for n in lists["--count"]):
        print("usage: test_results.py TESTS LOG [--count N] [--ran NAME...] [--skipped NAME...]")
        return 2
    try:
        tests = {m.group(1) for m in map(LABEL.match, lines(files[0])) if m}
        found = [m for m in map(RESULT.match, lines(files[1])) if m]
    except OSError as e:
        print("tests: FAIL, %s" % e)
        return 2
    if not tests:
        print("tests: FAIL, no test target in %s" % files[0])
        return 2
    skipped, ran = set(lists["--skipped"]), set(lists["--ran"])
    got, bad = {}, []
    for m in found:
        got.setdefault(m.group(1), set()).add((m.group(2) or "") + m.group(3))
    for n in lists["--count"]:
        if len(tests) != int(n):
            bad.append("the module has %d tests, expected %s" % (len(tests), n))
    for name in sorted((skipped | ran) - tests):
        bad.append("%s is expected to have %s, and there is no such test" % (name, "passed" if name in ran else "been skipped"))
    for name in sorted(set(got) - tests):
        bad.append("%s has a result and is not in %s" % (name, files[0]))
    for name in sorted(tests):
        want = "SKIPPED" if name in skipped and name not in ran else "PASSED"
        have = got.get(name)
        if have != {want}:
            bad.append("%s: %s, expected %s" % (name, " and ".join(sorted(have)) if have else "no result", want))
    for b in bad:
        print("  " + b)
    count = sum(1 for v in got.values() if v == {"PASSED"})
    print("tests: %s, %d passed, %d skipped as expected, of the module's %d%s" % (
        "FAIL" if bad else "OK", count, sum(1 for n in skipped if got.get(n) == {"SKIPPED"}), len(tests),
        "; %d not as expected" % len(bad) if bad else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
