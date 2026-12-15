"""h5pubconf_plants.py REFERENCE KIND ALLOWED_JSON: show that h5pubconf_diff.py catches faults, on
this runner's own CMake output.

The base is a correct render made from REFERENCE (upstream's CMake output on this runner): REFERENCE
with each macro whose allowance asks for the Bazel side unset turned into an #undef line. It must
pass (plant 0). It is made from REFERENCE, not taken from the Bazel render, so that a row whose own
render differs still shows each plant caught for its own fault alone. Each plant is a copy of the
base with one fault laid in, compared with REFERENCE by h5pubconf_diff.py, which must give the exit
status named:
0. the base: 0;
1. a defined H5_HAVE_* macro made an #undef line: 1;
2. a defined H5_SIZEOF_* value changed: 1;
3. H5_LDOUBLE_TO_FLOAT16_CORRECT given the value 2 on the Bazel side (its allowance covers the Bazel
   side unset, nothing else): 1;
4. H5_DEFAULT_PLUGINDIR given another value: 0 on mingw and mingw-gcc, whose allowance names it, 1
   on every other kind;
5. a comment line dropped: 1;
6. an empty file in place of the render: 2;
7. REFERENCE against itself: 0.
A plant that finds nothing to change (say, no defined H5_SIZEOF_* line) is a fault of the probe.
Prints one line per plant, then "plants: OK, all N caught as expected" or "plants: FAIL ...".
Exit 0 when every plant gives its status, 1 when one doesn't, 2 when a plant can't be laid in.
"""
import contextlib
import io
import os
import re
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import h5pubconf_diff  # noqa: E402


def lay(lines, pattern, replace):
    """Replace the first line matching pattern; None if none matches."""
    rx = re.compile(pattern)
    for i, line in enumerate(lines):
        if rx.match(line):
            out = list(lines)
            out[i] = replace(line)
            return out
    return None


def main(argv):
    if len(argv) != 3:
        print("usage: h5pubconf_plants.py REFERENCE KIND ALLOWED_JSON")
        return 2
    reference, kind, allowed = argv
    try:
        ref = h5pubconf_diff.read_lines(reference)
        rules = h5pubconf_diff.load_allowed(allowed)
    except (OSError, ValueError, KeyError) as e:
        print("plants: ERROR, %s" % e)
        return 2
    unset = {n for n, r in rules.items() if kind in r["kinds"] and r["bazel"] == "unset"}
    base = []
    for line in ref:
        m = h5pubconf_diff.macro(line)
        base.append("/* #undef %s */" % m[0] if m and m[0] in unset else line)
    plugin_status = 0 if kind in ("mingw", "mingw-gcc") else 1
    comment = re.compile(r"^/\* [A-Z][^#]*\*/$")
    plants = [
        ("the base, a correct render", 0, base),
        ("H5_HAVE_* made #undef", 1,
         lay(base, r"^#define H5_HAVE_\w+", lambda l: "/* #undef %s */" % l.split()[1])),
        ("H5_SIZEOF_* value changed", 1,
         lay(base, r"^#define H5_SIZEOF_\w+ \d+$", lambda l: "%s %d" % (l.rsplit(" ", 1)[0], int(l.rsplit(" ", 1)[1]) + 1))),
        ("H5_LDOUBLE_TO_FLOAT16_CORRECT set to 2", 1,
         lay(base, r"^(#define H5_LDOUBLE_TO_FLOAT16_CORRECT\b.*|/\* #undef H5_LDOUBLE_TO_FLOAT16_CORRECT \*/)$",
             lambda l: "#define H5_LDOUBLE_TO_FLOAT16_CORRECT 2")),
        ("H5_DEFAULT_PLUGINDIR changed", plugin_status,
         lay(base, r"^#define H5_DEFAULT_PLUGINDIR ", lambda l: '#define H5_DEFAULT_PLUGINDIR "/planted/plugin"')),
        ("a comment line dropped", 1, None),
        ("an empty render", 2, []),
        ("the reference against itself", 0, ref),
    ]
    for i, line in enumerate(base):
        if comment.match(line):
            plants[5] = (plants[5][0], 1, base[:i] + base[i + 1:])
            break
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        for n, (what, want, lines) in enumerate(plants):
            if lines is None:
                print("plant %d, %s: could not be laid in" % (n, what))
                print("plants: ERROR, plant %d could not be laid in" % n)
                return 2
            p = os.path.join(d, "plant%d.h" % n)
            with open(p, "w", encoding="utf-8", newline="\n") as f:
                f.write("\n".join(lines))
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                got = h5pubconf_diff.main([p, reference, kind, allowed])
            last = out.getvalue().strip().splitlines()[-1] if out.getvalue().strip() else ""
            ok = got == want
            bad += not ok
            print("plant %d, %s: exit %d, want %d, %s (%s)" % (n, what, got, want, "as expected" if ok else "NOT as expected", last))
    if bad:
        print("plants: FAIL, %d of %d not as expected" % (bad, len(plants)))
        return 1
    print("plants: OK, all %d as expected on %s" % (len(plants), kind))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
