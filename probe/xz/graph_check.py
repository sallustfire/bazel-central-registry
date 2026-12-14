"""graph_check.py GRAPH NAME@VERSION...: check the versions that `bazel mod graph` resolved.

GRAPH is the text output of `bazel mod graph`. Each NAME@VERSION must be the one and only version
of NAME in it; a NAME@ alone (no version) only prints what resolved. Prints one line per name, then
a last line "graph: OK" or "graph: FAIL". Exit 0 if every name matches, 1 if one is missing or at
another version, 2 if the graph can't be read or holds no module at all (never 1, so that a broken
listing can't look like a caught fault).
"""

import re
import sys

TOKEN = re.compile(r"(?<![A-Za-z0-9_.+~-])([a-z][a-z0-9_.-]*)@([^\s()]+)")


def main(argv):
    if len(argv) < 3:
        print("usage: graph_check.py GRAPH NAME@VERSION...", file=sys.stderr)
        return 2
    try:
        with open(argv[1], encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError as e:
        print("graph: CAN'T READ %s: %s" % (argv[1], e))
        return 2
    found = {}
    for name, version in TOKEN.findall(text):
        found.setdefault(name, set()).add(version)
    if not found:
        print("graph: CAN'T READ %s: no name@version in it" % argv[1])
        return 2
    bad = 0
    for want in argv[2:]:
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
    print("graph: %s" % ("OK" if not bad else "FAIL"))
    return bad


if __name__ == "__main__":
    sys.exit(main(sys.argv))
