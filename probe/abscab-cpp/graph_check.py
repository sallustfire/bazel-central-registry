#!/usr/bin/env python3
"""graph_check.py GRAPH NAME@VERSION ...: check what `bazel mod graph` resolved.

GRAPH is the text output of `bazel mod graph`. Each NAME@VERSION must be the only version of NAME
in it. NAME@ alone only prints what NAME resolved to. The last line is "graph: OK" or
"graph: FAIL". Exit 0 when every name matches, 1 when one doesn't, 2 when the graph can't be read
or holds no module (never 1, so a broken listing can't pass for a caught fault).
"""
import re
import sys

TOKEN = re.compile(r"(?<![A-Za-z0-9_.+~-])([a-z][a-z0-9_.-]*)@([^\s()]+)")


def main(argv):
    if len(argv) < 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        return 2
    try:
        with open(argv[0], encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError as e:
        print("graph: CAN'T READ %s: %s" % (argv[0], e))
        return 2
    found = {}
    for name, version in TOKEN.findall(text):
        found.setdefault(name, set()).add(version)
    if not found:
        print("graph: CAN'T READ %s: no name@version in it" % argv[0])
        return 2
    bad = 0
    for want in argv[1:]:
        name, _, version = want.partition("@")
        got = sorted(found.get(name, ()))
        shown = " ".join(name + "@" + v for v in got) or "(not in the graph)"
        if not version:
            print("graph: %s resolved %s" % (name, shown))
        elif got == [version]:
            print("graph: %s OK" % want)
        else:
            print("graph: FAIL, wanted %s, resolved %s" % (want, shown))
            bad = 1
    print("graph: %s" % ("FAIL" if bad else "OK"))
    return bad


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
