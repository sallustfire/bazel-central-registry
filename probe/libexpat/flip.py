#!/usr/bin/env python3
"""Check which of libexpat's compiles ran again, from Bazel's execution logs.

    python3 -I flip.py EXPECT FIRST AGAIN CHANGED...

Each file but EXPECT is the --execution_log_json_file of one build of @libexpat//... in one output
base: FIRST from nothing, AGAIN with nothing changed, then one for each change of the module's flags.
A log holds the actions that ran, and none that came from Bazel's action cache.

The compiles that take the module's flags are those of FIRST that name a flags file, @<...>copts.copts.
There must be EXPECT of them, counted by target and source. AGAIN must hold no compile of libexpat's,
and each CHANGED all of those that take the flags and no other: a compile that takes them and did
not run again would keep the old flags. Only compiles in the target configuration count.

Exit 0 if all hold, 1 if one doesn't, 2 on a usage error or a log that can't be read (one with no
compile of libexpat's in FIRST, too).
"""
import json
import re
import sys

FLAGS_FILE = re.compile(r"^@(?:.*/)?(?:testpat_)?copts\.copts$")


def spawns(path):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    decoder, at = json.JSONDecoder(), 0
    while True:
        while at < len(text) and text[at] in " \r\n\t":
            at += 1
        if at >= len(text):
            return
        one, at = decoder.raw_decode(text, at)
        yield one


def compiles(path):
    """{(target, source): it names a flags file} of libexpat's compiles that ran, target config."""
    out = {}
    for s in spawns(path):
        if s.get("mnemonic") != "CppCompile" or s.get("cacheHit"):
            continue
        m = re.match(r"@*libexpat[+~][^/]*(//.*)", s.get("targetLabel", ""))
        if not m:
            continue
        args = [a.replace("\\", "/") for a in s.get("commandArgs", [])]
        outputs = [o.replace("\\", "/") for o in s.get("listedOutputs", [])]
        if any(re.match(r"bazel-out/[^/]*-exec[^/]*/", o) for o in outputs):
            continue
        srcs = [a for a in args if a.endswith((".c", ".cc"))]
        if not srcs:
            raise ValueError("a compile of %s names no source file" % s["targetLabel"])
        src = re.sub(r"^.*libexpat[+~][^/]*/", "", srcs[-1])
        out[(m.group(1), src)] = any(FLAGS_FILE.match(a) for a in args)
    return out


def main(argv):
    if len(argv) < 4 or not argv[0].isdigit():
        print("usage: flip.py EXPECT FIRST AGAIN CHANGED...")
        return 2
    try:
        logs = [compiles(p) for p in argv[1:]]
    except (OSError, ValueError) as e:
        print("flip: CAN'T READ: %s" % e)
        return 2
    first, again, changed = logs[0], logs[1], logs[2:]
    if not first:
        print("flip: CAN'T READ: no compile of libexpat's in %s" % argv[1])
        return 2
    show = lambda keys: ", ".join("%s %s" % k for k in sorted(keys))
    takes = {k for k, v in first.items() if v}
    bad = []
    print("flip: first build: %d compiles, %d take the module's flags; without them: %s" % (
        len(first), len(takes), show(set(first) - takes) or "none"))
    if len(takes) != int(argv[0]):
        bad.append("%d compiles take the flags, not %s" % (len(takes), argv[0]))
    print("flip: nothing changed: %d compile(s) ran again" % len(again))
    if again:
        bad.append("with nothing changed, these ran again: %s" % show(again))
    for path, ran in zip(argv[3:], changed):
        kept, more = takes - set(ran), set(ran) - takes
        print("flip: %s: %d of the %d ran again, and %d other(s)" % (
            re.split(r"[/\\]", path)[-1], len(takes) - len(kept), len(takes), len(more)))
        if kept:
            bad.append("%s: kept the old flags: %s" % (path, show(kept)))
        if more:
            bad.append("%s: ran again though they take no flags: %s" % (path, show(more)))
    for b in bad:
        print("flip: FAIL, " + b)
    print("flip: FAIL, %d problem(s)" % len(bad) if bad else
          "flip: OK, each of %d change(s) compiled all %d again and nothing else" % (len(changed), len(takes)))
    return 1 if bad else 0


if __name__ == "__main__":
    # As in flags.py: an unexpected failure must not look like a stale compile.
    try:
        rc = main(sys.argv[1:])
    except Exception:
        import traceback
        traceback.print_exc(file=sys.stdout)
        print("flip: CAN'T READ: flip.py failed")
        rc = 2
    sys.exit(rc)
