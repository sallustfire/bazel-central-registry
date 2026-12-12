#!/usr/bin/env python3
"""Fail unless a registry entry's source.json matches the files it names.

    python3 -I source_check.py MODULE_VERSION_DIR TARBALL

MODULE_VERSION_DIR is the entry, such as modules/lz4/1.11.1, as the pinned registry commit has it.
The tarball's SHA-256 must equal source.json's integrity; each file under overlay/ must be listed,
each listed file must exist, and each must have the listed SHA-256; and overlay/MODULE.bazel must be
the entry's MODULE.bazel byte for byte. This is what the registry reads when it serves the module,
so a stale hash fails here, not first in a user's fetch. Exit 0 when all hold, 1 when one doesn't,
2 on a usage error or an entry with no overlay.
"""
import base64
import hashlib
import json
import os
import sys


def sri(path):
    with open(path, "rb") as f:
        return "sha256-" + base64.b64encode(hashlib.sha256(f.read()).digest()).decode()


def main(argv):
    if len(argv) != 2:
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    entry, tarball = argv
    with open(os.path.join(entry, "source.json"), encoding="utf-8") as f:
        src = json.load(f)
    listed = src.get("overlay") or {}
    ov = os.path.join(entry, "overlay")
    if not listed or not os.path.isdir(ov):
        print("source_check: the entry has no overlay")
        return 2
    present = sorted(
        os.path.relpath(os.path.join(r, n), ov).replace(os.sep, "/")
        for r, _, ns in os.walk(ov)
        for n in ns
    )
    bad = []
    got = sri(tarball)
    if got != src.get("integrity"):
        bad.append("tarball %s, source.json %s" % (got, src.get("integrity")))
    for name in sorted(set(present) - set(listed)):
        bad.append("overlay/%s is not in source.json" % name)
    for name in sorted(set(listed) - set(present)):
        bad.append("source.json lists overlay/%s, which is missing" % name)
    for name in sorted(set(listed) & set(present)):
        h = sri(os.path.join(ov, name))
        if h != listed[name]:
            bad.append("overlay/%s is %s, source.json says %s" % (name, h, listed[name]))
    with open(os.path.join(entry, "MODULE.bazel"), "rb") as a, open(os.path.join(ov, "MODULE.bazel"), "rb") as b:
        if a.read() != b.read():
            bad.append("overlay/MODULE.bazel differs from the entry's MODULE.bazel")
    for b in bad:
        print("source_check: FAIL, " + b)
    if bad:
        return 1
    print("source_check: OK, tarball and %d overlay files match source.json" % len(listed))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
