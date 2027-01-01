"""test_results.py TESTS LOG [--skipped NAME...] [--left-out NAME...]: what became of every test.

TESTS is `bazel query` output, every test target of the packages a run was asked for. LOG is the
output of that `bazel test`. NAMEs are labels without the repository, such as //test:H5TEST-dt_arith.
Bazel passes a run whose tests were skipped as incompatible with the platform, so the exit status
alone would let a test drop out of a row unseen. This fails unless every test in TESTS
- PASSED, at the first try, in this run;
- or is named under --skipped, and was SKIPPED;
- or is named under --left-out, and has no result.
A name that is not in TESTS, and a result of a test that is not in TESTS, fail too. Prints each test
that is not as it should be, then one line that starts "tests: OK" or "tests: FAIL". Exit 0 or 1; 2
when an input can't be read or TESTS names no test.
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
    lists = {"--skipped": [], "--left-out": []}
    at, files = None, []
    for a in argv:
        if a in lists:
            at = lists[a]
        else:
            (files if at is None else at).append(a)
    if len(files) != 2:
        print("usage: test_results.py TESTS LOG [--skipped NAME...] [--left-out NAME...]")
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
    skipped, left_out = set(lists["--skipped"]), set(lists["--left-out"])
    got, bad = {}, []
    for m in found:
        got.setdefault(m.group(1), set()).add((m.group(2) or "") + m.group(3))
    for name in sorted((skipped | left_out) - tests):
        bad.append("%s is expected to be skipped or left out, and there is no such test" % name)
    for name in sorted(set(got) - tests):
        bad.append("%s has a result and is not in %s" % (name, files[0]))
    for name in sorted(tests):
        want = None if name in left_out else "SKIPPED" if name in skipped else "PASSED"
        have = got.get(name)
        if have != (None if want is None else {want}):
            bad.append("%s: %s, expected %s" % (name, " and ".join(sorted(have)) if have else "no result", want or "none"))
    for b in bad:
        print("  " + b)
    count = sum(1 for v in got.values() if v == {"PASSED"})
    print("tests: %s, %d passed, %d skipped as expected, %d left out, of the module's %d%s" % (
        "FAIL" if bad else "OK", count, sum(1 for n in skipped if got.get(n) == {"SKIPPED"}), len(left_out & tests),
        len(tests), "; %d not as expected" % len(bad) if bad else ""))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
