"""h5pubconf_diff.py RENDERED REFERENCE KIND ALLOWED_JSON: compare the H5pubconf.h that the module
rendered under Bazel with the one upstream's own CMake configure wrote on the same runner.

Both files come from the same template (src/H5pubconf.h.in, configure_file @ONLY), so they must
agree line for line. A line that differs must be a macro line in both, for the same name: a
"#define NAME VALUE" or CMake's "/* #undef NAME */". Such a difference passes only if ALLOWED_JSON
lists NAME for this toolchain KIND (gnu, apple, msvc, mingw, mingw-gcc), and the rendered side shows
what the list asks: "unset" (an #undef line) or "value" (the one value listed). Every other difference fails: a value, a
macro defined on one side only, a line added, removed or changed outside a macro.

Line endings are ignored (CR before LF), as is trailing white space. Prints each difference, each
allowance that was not needed (the line agrees), then a last line "h5pubconf: OK ..." or
"h5pubconf: FAIL ...". Exit 0 when the files agree but for allowed lines, 1 when they don't, 2 when
an input is missing, empty or not an H5pubconf.h (never 1, so that a broken input can't look like a
caught difference, nor 0).
"""
import difflib
import json
import re
import sys

DEFINE = re.compile(r"^#define\s+(\w+)(?:\s+(.*))?$")
UNDEF = re.compile(r"^/\*\s*#undef\s+(\w+)\s*\*/$")
KINDS = ("gnu", "apple", "msvc", "mingw", "mingw-gcc")
# Fewer macro lines than this means the file is not a rendered H5pubconf.h (2.3.1's has about 200).
MIN_MACROS = 100


def read_lines(path):
    with open(path, "rb") as f:
        data = f.read()
    text = data.decode("utf-8", errors="replace")
    return [line.rstrip("\r").rstrip() for line in text.split("\n")]


def macro(line):
    """(name, value) for a macro line; value None for an #undef line; None if not a macro line."""
    m = DEFINE.match(line)
    if m:
        return m.group(1), (m.group(2) or "").strip()
    m = UNDEF.match(line)
    if m:
        return m.group(1), None
    return None


def show(value):
    return "unset" if value is None else ("defined, empty" if value == "" else value)


def check_input(lines, path):
    n = sum(1 for line in lines if macro(line))
    if n < MIN_MACROS or not any(line.strip() == "#define H5pubconf_H" for line in lines):
        return "%s is not a rendered H5pubconf.h (%d macro lines, H5pubconf_H guard %s)" % (
            path, n, "present" if any(line.strip() == "#define H5pubconf_H" for line in lines) else "missing")
    return None


def compare(rendered, reference, kind, allowed):
    """Returns (failures, allowed_hits, same_macros, unused) for two lists of lines."""
    failures, hits = [], []
    same = 0
    if len(rendered) != len(reference):
        diff = list(difflib.unified_diff(reference, rendered, "cmake", "bazel", lineterm="", n=1))
        failures.append("the files have %d (Bazel) and %d (CMake) lines:\n%s" % (
            len(rendered), len(reference), "\n".join(diff[:80])))
        return failures, hits, same, []
    differing = set()
    for i, (b, c) in enumerate(zip(rendered, reference), 1):
        mb, mc = macro(b), macro(c)
        if b == c:
            if mb:
                same += 1
            continue
        if not mb or not mc or mb[0] != mc[0]:
            failures.append("line %d differs outside a macro:\n  bazel: %s\n  cmake: %s" % (i, b, c))
            continue
        name = mb[0]
        differing.add(name)
        rule = allowed.get(name)
        if rule and kind in rule["kinds"] and mb[1] == rule.get("value"):
            hits.append("allowed, line %d, %s: bazel %s, cmake %s. Why: %s" % (
                i, name, show(mb[1]), show(mc[1]), rule["why"]))
        else:
            why = ("not listed" if not rule else
                   "listed, but not for %s" % kind if kind not in rule["kinds"] else
                   "listed only with the Bazel side %s" % show(rule.get("value")))
            failures.append("line %d, %s: bazel %s, cmake %s (%s)" % (i, name, show(mb[1]), show(mc[1]), why))
    unused = sorted(n for n, r in allowed.items() if kind in r["kinds"] and n not in differing)
    return failures, hits, same, unused


def load_allowed(path):
    with open(path, encoding="utf-8") as f:
        allowed = json.load(f)["allowed"]
    for name, rule in allowed.items():
        if not re.fullmatch(r"H5_\w+", name) or rule.get("bazel") not in ("unset", "value") \
                or (rule["bazel"] == "value") != bool(rule.get("value")) \
                or not rule.get("why") or not set(rule.get("kinds") or ()) <= set(KINDS) or not rule.get("kinds"):
            raise ValueError("bad allowance for %s: %r" % (name, rule))
    return allowed


def main(argv):
    if len(argv) != 4 or argv[2] not in KINDS:
        print("usage: h5pubconf_diff.py RENDERED REFERENCE {%s} ALLOWED_JSON" % ",".join(KINDS))
        print("h5pubconf: ERROR, usage")
        return 2
    try:
        rendered, reference = read_lines(argv[0]), read_lines(argv[1])
        allowed = load_allowed(argv[3])
    except (OSError, ValueError, KeyError) as e:
        print("h5pubconf: ERROR, %s" % e)
        return 2
    for lines, path in ((rendered, argv[0]), (reference, argv[1])):
        bad = check_input(lines, path)
        if bad:
            print("h5pubconf: ERROR, %s" % bad)
            return 2
    failures, hits, same, unused = compare(rendered, reference, argv[2], allowed)
    for h in hits:
        print(h)
    for f in failures:
        print("DIFFERS, " + f)
    for n in unused:
        print("allowance not needed on %s: %s agrees" % (argv[2], n))
    if failures:
        print("h5pubconf: FAIL, %d difference(s) not allowed; %d allowed (%s)" % (
            len(failures), len(hits), ", ".join(h.split(", ")[2].split(":")[0] for h in hits) or "none"))
        return 1
    print("h5pubconf: OK on %s, %d lines, %d macro lines the same, %d allowed difference(s)%s" % (
        argv[2], len(rendered), same, len(hits),
        " (" + ", ".join(h.split(", ")[2].split(":")[0] for h in hits) + ")" if hits else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
