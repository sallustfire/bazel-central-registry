#!/usr/bin/env python3
"""Fail unless libexpat's compiles carry the settings the overlay gives this toolchain.

    python3 -I flags.py AQUERY_JSON KIND

AQUERY_JSON is `bazel aquery --include_param_files --output=jsonproto` of the C compiles under
@libexpat//:libexpat and @libexpat//tests:runtests. KIND is the toolchain the row runs:

- msvc: Microsoft's cl.exe, Bazel's default Windows toolchain. Every compile of the module carries
  XML_STATIC (else expat_external.h declares the API __declspec(dllimport) and a dependent's link
  fails) and neither GNU flag (cl.exe only warns about them, D9002, so a build would not show it);
  the library compiles lib/random_rand_s.c, its Windows entropy source;
- mingw: the llvm module's hermetic clang for x86_64-w64-windows-gnu (the MinGW-w64 ABI). Every
  compile carries XML_STATIC and both GNU flags (the overlay keys them on the compiler, not on the
  operating system), and the library compiles lib/random_rand_s.c;
- gnu: GCC or Clang on Linux or macOS. Every compile carries both GNU flags and no XML_STATIC, and
  lib/random_rand_s.c is not compiled.

For every kind: :libexpat carries no XML_TESTING, while :testpat and the tests carry it on every
compile; :libexpat and :testpat compile the same sources. The GNU flags are configure's AM_CFLAGS
-fexceptions and -fno-strict-aliasing.

Only compiles in the target configuration count; the exec configuration builds
rules_cc_autoconf's own tools. Exit 0 when all hold, 1 when one doesn't, 2 on a usage error or a
listing with no compile of the module.
"""
import collections
import json
import os
import re
import sys

GNU_FLAGS = ("-fexceptions", "-fno-strict-aliasing")
TRIPLE = "x86_64-w64-windows-gnu"
TOOLCHAIN_REPO = "llvm_toolchain_minimal"
LIB, TESTLIB, TESTS = "//:libexpat", "//:testpat", "//tests:runtests"


def repo_and_target(label):
    head, _, rest = label.lstrip("@").partition("//")
    return head.split("+")[0].split("~")[0] or "main", "//" + rest


def defines(args):
    """Names given with -D, /D, or as a separate argument after -D or /D."""
    out = set()
    for i, a in enumerate(args):
        for p in ("-D", "/D"):
            if a == p and i + 1 < len(args):
                out.add(args[i + 1].split("=")[0])
            elif a.startswith(p) and len(a) > 2:
                out.add(a[2:].split("=")[0])
    return out


def source(args):
    srcs = [a for a in args if a.replace("\\", "/").endswith((".c", ".cc", ".cpp"))]
    return srcs[-1].replace("\\", "/") if srcs else None


def target_triple(args):
    for i, a in enumerate(args):
        if a in ("-target", "--target") and i + 1 < len(args):
            return args[i + 1]
        if a.startswith("--target="):
            return a.split("=", 1)[1]
    return None


def main(argv):
    if len(argv) != 2 or argv[1] not in ("msvc", "mingw", "gnu"):
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    path, kind = argv
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    cfg = {c["id"]: c for c in d.get("configuration", [])}
    tgt = {t["id"]: t["label"] for t in d.get("targets", [])}
    bad = []
    seen = collections.defaultdict(set)
    count = collections.Counter()
    tools = collections.Counter()
    for a in d.get("actions", []):
        c = cfg[a["configurationId"]]
        if c.get("isTool") or "-exec" in c.get("mnemonic", ""):
            continue
        repo, target = repo_and_target(tgt[a["targetId"]])
        if repo != "libexpat" or target not in (LIB, TESTLIB, TESTS):
            continue
        args = list(a.get("arguments") or [])
        for pf in a.get("paramFiles", []):
            args += pf.get("arguments", [])
        src = source(args)
        if not src:
            bad.append("%s: a compile names no source file" % target)
            continue
        # external/libexpat+/lib/x.c, or a copy at bazel-out/<cfg>/bin/external/libexpat+/lib/x.c
        m = re.search(r"(?:^|/)libexpat[+~][^/]*/(.+)$", src)
        name = m.group(1) if m else src
        seen[target].add(name)
        count[target] += 1
        tools[os.path.basename(args[0].replace("\\", "/")) if args else "?"] += 1
        what = "%s %s" % (target, name)
        ds = defines(args)
        has = set(args)
        if kind in ("msvc", "mingw") and "XML_STATIC" not in ds:
            bad.append("%s: no XML_STATIC" % what)
        if kind == "gnu" and "XML_STATIC" in ds:
            bad.append("%s: XML_STATIC outside Windows" % what)
        for flag in GNU_FLAGS:
            if kind == "msvc" and flag in has:
                bad.append("%s: %s given to cl.exe" % (what, flag))
            if kind in ("mingw", "gnu") and flag not in has:
                bad.append("%s: no %s" % (what, flag))
        if target == LIB and "XML_TESTING" in ds:
            bad.append("%s: XML_TESTING in the users' library" % what)
        if target in (TESTLIB, TESTS) and "XML_TESTING" not in ds:
            bad.append("%s: no XML_TESTING" % what)
        if kind == "mingw":
            prog = args[0].replace("\\", "/") if args else ""
            base = prog.rsplit("/", 1)[-1].lower()
            if base.endswith(".exe"):
                base = base[:-4]
            if base not in ("clang", "clang++") or TOOLCHAIN_REPO not in prog:
                bad.append("%s: not the hermetic clang: %s" % (what, prog))
            if target_triple(args) != TRIPLE:
                bad.append("%s: not for %s: %s" % (what, TRIPLE, target_triple(args)))
    for t in (LIB, TESTLIB, TESTS):
        if not count[t]:
            print("flags: no compile of @libexpat%s in the listing" % t)
            return 2
    rand_s = "lib/random_rand_s.c"
    if kind in ("msvc", "mingw") and rand_s not in seen[LIB]:
        bad.append("%s: %s not compiled on Windows" % (LIB, rand_s))
    if kind == "gnu" and rand_s in seen[LIB]:
        bad.append("%s: %s compiled outside Windows" % (LIB, rand_s))
    if seen[LIB] != seen[TESTLIB]:
        bad.append("%s and %s compile different sources: %s" % (
            LIB, TESTLIB, " ".join(sorted(seen[LIB] ^ seen[TESTLIB]))))
    print("flags: %s; compiles: %s; by %s" % (
        kind, ", ".join("@libexpat%s %d" % (t, count[t]) for t in (LIB, TESTLIB, TESTS)),
        ", ".join("%s %d" % kv for kv in sorted(tools.items()))))
    print("flags: the library's sources: %s" % " ".join(sorted(seen[LIB])))
    for b in bad:
        print("flags: FAIL, " + b)
    if bad:
        print("flags: FAIL, %d problem(s)" % len(bad))
        return 1
    print("flags: OK, all %d compiles carry the %s settings" % (sum(count.values()), kind))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
