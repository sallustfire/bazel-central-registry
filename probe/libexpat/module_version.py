#!/usr/bin/env python3
"""Print the module that a fetched repository declares, and check its version.

    python3 -I module_version.py OUTPUT_BASE REPO [VERSION]

Reads OUTPUT_BASE/external/REPO/MODULE.bazel, where REPO is a canonical repository name such as
snappy+, and prints "REPO: NAME@VERSION" from its module() call. A registry module's MODULE.bazel
after its patches is the registry's own (the registry checks that), so this is the version that
the graph resolved, read without `bazel mod`, which evaluates every module extension in the graph
and so fails on an extension that the build never uses. A module that declares no version, as one
fetched by git_override may, prints as NAME@(none). With VERSION, exit 1 unless the module declares
that version. Exit 2 if the file is missing or its module() declares no name.
"""
import os
import re
import sys

MODULE = re.compile(r"\bmodule\s*\((.*?)\)", re.S)


def attr(body, key):
    m = re.search(r"\b%s\s*=\s*\"([^\"]*)\"" % key, body)
    return m and m.group(1)


def main(argv):
    if len(argv) not in (2, 3):
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    path = os.path.join(argv[0], "external", argv[1], "MODULE.bazel")
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        print("module_version: %s: can't read %s (%s)" % (argv[1], path, e.strerror))
        return 2
    m = MODULE.search(re.sub(r"(?m)#.*$", "", text))
    name, version = m and attr(m.group(1), "name"), m and attr(m.group(1), "version")
    if not name:
        print("module_version: %s: no module() name in %s" % (argv[1], path))
        return 2
    shown = version or "(none)"
    print("%s: %s@%s" % (argv[1], name, shown))
    if len(argv) == 3 and version != argv[2]:
        print("module_version: FAIL, %s is %s@%s, not %s" % (argv[1], name, shown, argv[2]))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
