"""Checks that cases.bzl lists exactly the *.test files of libzip's regress/."""

import os
import sys


def main():
    listed = set(sys.argv[1].split(","))
    found = {os.path.basename(path)[:-5] for path in sys.argv[2:] if path.endswith(".test")}
    for name in sorted(found - listed):
        print(f"{name}.test is not in cases.bzl")
    for name in sorted(listed - found):
        print(f"{name} is in cases.bzl, but regress/ has no {name}.test")
    print(f"{len(listed)} listed, {len(found)} found")
    return 0 if listed == found else 1


if __name__ == "__main__":
    sys.exit(main())
