#!/usr/bin/env python3
"""Fail unless libexpat's library files have the expected names and no two files collide.

    python3 -I names.py AQUERY_JSON KIND SRC

AQUERY_JSON is `bazel aquery --output=jsonproto` of @libexpat//... and its dependents, SRC the
module's source tree, KIND as for names.sh. Names are compared without case, as Windows and macOS do.

- The static library of @libexpat//:expat is libexpat.a, or expat.lib with cl.exe, whose toolchain
  adds no "lib". No library file of the target is called liblibexpat.
- No two outputs of the build share a path, and none sits where another has a folder.
- No other library of the same configuration has the same file name.
- None of the target's library files has the path of a file or folder in the module's source.

Exit 0 when all hold, 1 when one doesn't, 2 when the listing or the tree can't be read.
"""
import collections
import json
import os
import re
import sys

STATIC = {"gnu": "libexpat.a", "msvc": "expat.lib", "mingw": "libexpat.a", "mingw-gcc": "libexpat.a"}
LIBRARY = re.compile(r"\.(a|lib|so|dylib|dll)$", re.I)
OURS = re.compile(r"^@*libexpat[+~][^/]*//:expat$|^@libexpat//:expat$")
IN_MODULE = re.compile(r"^bazel-out/[^/]+/bin/external/libexpat[+~][^/]*/(.+)$")


def source_paths(src):
    """Every file and folder under SRC, relative, less Bazel's links and the nested test module."""
    out = set()
    for top, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if not d.startswith("bazel-") and d != "bcr_test"]
        for name in dirs + files:
            out.add(os.path.relpath(os.path.join(top, name), src).replace("\\", "/").casefold())
    return out


def main(argv):
    if len(argv) != 3 or argv[1] not in STATIC:
        print("usage: names.py AQUERY_JSON %s SRC" % "|".join(STATIC))
        return 2
    path, kind, src = argv
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    fragments = {p["id"]: p for p in d.get("pathFragments", [])}
    artifacts = {a["id"]: a["pathFragmentId"] for a in d.get("artifacts", [])}
    labels = {t["id"]: t["label"] for t in d.get("targets", [])}

    def exec_path(artifact):
        parts, at = [], artifacts[artifact]
        while at:
            parts.append(fragments[at]["label"])
            at = fragments[at].get("parentId")
        return "/".join(reversed(parts)).replace("\\", "/")

    owner = {}  # output path -> the label whose action makes it
    for a in d.get("actions", []):
        for o in a.get("outputIds", []):
            owner[exec_path(o)] = labels[a["targetId"]]
    ours = sorted(p for p, t in owner.items()
                  if OURS.match(t) and LIBRARY.search(p) and "-exec" not in p and "/_solib" not in p)
    tree = source_paths(src)
    if not ours or "lib/expat.h" not in tree:
        print("names: CAN'T READ: %d library file(s) of :expat in the listing, %d path(s) under %s" % (
            len(ours), len(tree), src))
        return 2
    bad = []
    print("names: the library's files: %s" % " ".join(ours))
    if STATIC[kind] not in [os.path.basename(p) for p in ours]:
        bad.append("no %s among them" % STATIC[kind])
    bad += ["%s has lib twice" % p for p in ours if "liblib" in os.path.basename(p)]

    folded = collections.defaultdict(set)
    for p in owner:
        folded[p.casefold()].add(p)
    bad += ["these differ by case alone: %s" % " ".join(sorted(v)) for v in folded.values() if len(v) > 1]
    for p in owner:
        if ".runfiles/" in p:
            continue  # Bazel lists a runfiles folder and the manifest in it.
        up = p.casefold()
        while "/" in up:
            up = up.rsplit("/", 1)[0]
            if up in folded:
                bad.append("%s sits under the file %s" % (p, " ".join(folded[up])))

    def where(p):
        return p.split("/")[1], os.path.basename(p).casefold()
    libraries = collections.defaultdict(set)
    for p in owner:
        if LIBRARY.search(p) and "/_solib" not in p:
            libraries[where(p)].add(p)
    for p in ours:
        others = libraries[where(p)] - {p}
        if others:
            bad.append("%s has the file name of %s" % (p, " ".join(sorted(others))))
        m = IN_MODULE.match(p)
        if not m:
            bad.append("%s is not in the module's own output folder" % p)
        elif m.group(1).casefold() in tree:
            bad.append("%s has the path of a file in the module's source" % p)
    for b in bad:
        print("names: FAIL, " + b)
    if bad:
        print("names: FAIL, %d problem(s)" % len(bad))
        return 1
    print("names: OK, built as %s, and none of %d files collide" % (
        ", ".join(sorted({os.path.basename(p) for p in ours})), len(owner)))
    return 0


if __name__ == "__main__":
    # As in flags.py: an unexpected failure must not look like a wrong name.
    try:
        rc = main(sys.argv[1:])
    except Exception:
        import traceback
        traceback.print_exc(file=sys.stdout)
        print("names: CAN'T READ: names.py failed")
        rc = 2
    sys.exit(rc)
