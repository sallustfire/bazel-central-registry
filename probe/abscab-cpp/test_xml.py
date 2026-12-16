#!/usr/bin/env python3
"""test_xml.py TESTLOGS PACKAGE_GLOB TARGET WANT: count the cases of one gtest target.

Finds TESTLOGS/<PACKAGE_GLOB>/TARGET/test.xml (the package glob covers the repository's directory
name, which differs between Bazel 7 and later). Prints each case with its time, then a last line
"cases: P passed, F failed, of WANT". Exit 0 when exactly one such file holds WANT cases and every
one passed, 1 when not, 2 when no file or more than one is found.
"""
import glob
import os
import sys
import xml.etree.ElementTree as ET


def main(argv):
    if len(argv) != 4:
        print(__doc__.strip().splitlines()[0])
        return 2
    logs, package, target, want = argv[0], argv[1], argv[2], int(argv[3])
    files = sorted(glob.glob(os.path.join(logs, package, target, "test.xml")))
    if len(files) != 1:
        print("cases: CAN'T READ: %d test.xml files for %s/%s under %s: %s" % (len(files), package, target, logs, files))
        return 2
    passed = failed = 0
    for case in ET.parse(files[0]).getroot().iter("testcase"):
        name = "%s.%s" % (case.get("classname", "?"), case.get("name", "?"))
        bad = case.find("failure") is not None or case.find("error") is not None
        ran = case.get("status", "run") == "run" and case.find("skipped") is None
        ok = ran and not bad
        passed += ok
        failed += not ok
        print("%s %s %ss" % ("PASSED" if ok else "FAILED", name, case.get("time", "?")))
        for f in case.findall("failure"):
            print("  " + (f.get("message") or "").replace("\n", "\n  ")[:600])
    print("cases: %d passed, %d failed, of %d" % (passed, failed, want))
    return 0 if passed == want and failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
