#!/usr/bin/env python3
"""Fail unless libexpat's compiles carry the settings the overlay gives this toolchain.

    python3 -I flags.py AQUERY_JSON KIND

AQUERY_JSON is `bazel aquery --features=-compiler_param_file --include_param_files
--output=jsonproto` of the C compiles under @libexpat//:libexpat, @libexpat//tests:runtests and
@libexpat//xmlwf:xmlwf.
Bazel's cl.exe toolchain (rules_cc's msvc_x64) enables compiler_param_file, so a compile passes
cl.exe only "@<object>.params"; Bazel 7.4.0 and 9.3.3 list no param file for a C++ compile, even
with --include_param_files, so the listing shows neither source nor settings (Bazel 10.0.0rc4
expands it). With the feature off the same arguments are listed inline. A compile that still names
an unlisted param file is reported, never skipped. KIND is the toolchain the row runs:

- msvc: Microsoft's cl.exe, Bazel's default Windows toolchain. Every compile of the module carries
  XML_STATIC (else expat_external.h declares the API __declspec(dllimport) and a dependent's link
  fails) and neither GNU flag (cl.exe only warns about them, D9002, so a build would not show it);
  the library compiles lib/random_rand_s.c, its Windows entropy source;
- mingw: the llvm module's hermetic clang for x86_64-w64-windows-gnu (the MinGW-w64 ABI). Every
  compile carries XML_STATIC and both GNU flags (the overlay keys them on the compiler, not on the
  operating system), and the library compiles lib/random_rand_s.c;
- mingw-gcc: MSYS2's MinGW-w64 GCC through Bazel's own MinGW toolchain (compiler "mingw-gcc"), the
  floor row's. The same settings as mingw, and every compile's program is gcc or g++ in
  C:/msys64/mingw64/bin;
- gnu: GCC or Clang on Linux or macOS. Every compile carries both GNU flags and no XML_STATIC, and
  lib/random_rand_s.c is not compiled.

For every kind: :libexpat carries no XML_TESTING, while :testpat and the tests carry it on every
compile; :libexpat and :testpat compile the same sources. The GNU flags are configure's AM_CFLAGS
-fexceptions and -fno-strict-aliasing.

xmlwf, upstream's checker program, takes the same settings as the library, and no XML_TESTING. It
compiles its own copy of lib/xcs.c, as xmlwf/Makefile.am does, and one file reader: on Windows
(msvc, mingw, mingw-gcc) xmlwf/readfilemap.c, as configure picks under MinGW and CMake everywhere; elsewhere
xmlwf/unixfilemap.c, as configure picks where mmap works. With cl.exe (msvc) every xmlwf compile
defines WIN32: xmlwf.c includes <unistd.h> unless WIN32 is defined, cl.exe predefines only _WIN32,
and upstream's CMake adds /DWIN32. With mingw, mingw-gcc and gnu no compile of xmlwf is given WIN32 (MinGW's
compilers predefine it themselves), and for every kind no compile of the library or its tests is.

Only compiles in the target configuration count; the exec configuration builds
rules_cc_autoconf's own tools. Exit 0 when all hold, 1 when one doesn't, 2 on a usage error or a
listing it can't read: no compile of one of the four targets, or a compile whose arguments are in
a param file the listing doesn't expand. Every problem found prints before any exit.
"""
import collections
import json
import os
import re
import sys

GNU_FLAGS = ("-fexceptions", "-fno-strict-aliasing")
TRIPLE = "x86_64-w64-windows-gnu"
TOOLCHAIN_REPO = "llvm_toolchain_minimal"
# Bazel 7's mingw-gcc toolchain: <MSYS2 root from BAZEL_SH>/mingw64/bin, lower-cased.
GCC_DIR = "c:/msys64/mingw64/bin/"
LIB, TESTLIB, TESTS = "//:libexpat", "//:testpat", "//tests:runtests"
XMLWF = "//xmlwf:xmlwf"
TARGETS = (LIB, TESTLIB, TESTS, XMLWF)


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
    if len(argv) != 2 or argv[1] not in ("msvc", "mingw", "mingw-gcc", "gnu"):
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    path, kind = argv
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError) as e:
        print("flags: CAN'T READ the listing %s: %s" % (path, e))
        return 2
    cfg = {c["id"]: c for c in d.get("configuration", [])}
    tgt = {t["id"]: t["label"] for t in d.get("targets", [])}
    bad = []
    seen = collections.defaultdict(set)
    count = collections.Counter()
    tools = collections.Counter()
    unread = collections.Counter()
    unread_eg = {}
    listing = collections.Counter()
    for a in d.get("actions", []):
        c = cfg[a["configurationId"]]
        listing["%s %s%s" % (tgt[a["targetId"]], c.get("mnemonic", "?"),
                             " (tool)" if c.get("isTool") else "")] += 1
        if c.get("isTool") or "-exec" in c.get("mnemonic", ""):
            continue
        repo, target = repo_and_target(tgt[a["targetId"]])
        if repo != "libexpat" or target not in TARGETS:
            continue
        args = list(a.get("arguments") or [])
        listed = set()
        for pf in a.get("paramFiles", []):
            args += pf.get("arguments", [])
            listed.add(pf.get("execPath", "").replace("\\", "/"))
        hidden = [x for x in args if x.startswith("@") and x[1:].replace("\\", "/") not in listed]
        if hidden:
            unread[target] += 1
            if unread[target] == 1:
                unread_eg[target] = " ".join(args)
            continue
        src = source(args)
        if not src:
            bad.append("%s: a compile names no source file: %s" % (target, " ".join(args)))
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
        if kind in ("msvc", "mingw", "mingw-gcc") and "XML_STATIC" not in ds:
            bad.append("%s: no XML_STATIC" % what)
        if kind == "gnu" and "XML_STATIC" in ds:
            bad.append("%s: XML_STATIC outside Windows" % what)
        for flag in GNU_FLAGS:
            if kind == "msvc" and flag in has:
                bad.append("%s: %s given to cl.exe" % (what, flag))
            if kind in ("mingw", "mingw-gcc", "gnu") and flag not in has:
                bad.append("%s: no %s" % (what, flag))
        if target == XMLWF and kind == "msvc" and "WIN32" not in ds:
            bad.append("%s: no WIN32 (xmlwf.c then includes <unistd.h>)" % what)
        if target == XMLWF and kind in ("mingw", "mingw-gcc", "gnu") and "WIN32" in ds:
            bad.append("%s: WIN32 given outside Microsoft's compilers" % what)
        if target != XMLWF and "WIN32" in ds:
            bad.append("%s: WIN32 given to the library or its tests" % what)
        if target in (LIB, XMLWF) and "XML_TESTING" in ds:
            bad.append("%s: XML_TESTING in the users' library" % what)
        if target in (TESTLIB, TESTS) and "XML_TESTING" not in ds:
            bad.append("%s: no XML_TESTING" % what)
        if kind == "mingw-gcc":
            prog = args[0].replace("\\", "/").lower() if args else ""
            if prog.endswith(".exe"):
                prog = prog[:-4]
            if prog not in (GCC_DIR + "gcc", GCC_DIR + "g++"):
                bad.append("%s: not MSYS2's MinGW-w64 GCC: %s" % (what, args[0] if args else "?"))
        if kind == "mingw":
            prog = args[0].replace("\\", "/") if args else ""
            base = prog.rsplit("/", 1)[-1].lower()
            if base.endswith(".exe"):
                base = base[:-4]
            if base not in ("clang", "clang++") or TOOLCHAIN_REPO not in prog:
                bad.append("%s: not the hermetic clang: %s" % (what, prog))
            if target_triple(args) != TRIPLE:
                bad.append("%s: not for %s: %s" % (what, TRIPLE, target_triple(args)))
    unusable = []
    for t in TARGETS:
        if unread[t]:
            unusable.append("%d compile(s) of @libexpat%s pass their arguments in a param file the "
                            "listing doesn't expand (aquery needs --features=-compiler_param_file), "
                            "e.g. %s" % (unread[t], t, unread_eg[t]))
        if not count[t] and not unread[t]:
            unusable.append("no compile of @libexpat%s in the listing" % t)
    if unusable:
        print("flags: %s; compiles read: %s; by %s" % (
            kind, ", ".join("@libexpat%s %d" % (t, count[t]) for t in TARGETS),
            ", ".join("%s %d" % kv for kv in sorted(tools.items())) or "none"))
        print("flags: the listing holds %d action(s)%s" % (
            sum(listing.values()), "".join("\nflags:   %s: %d" % kv for kv in sorted(listing.items()))))
        for b in bad:
            print("flags: FAIL, " + b)
        for u in unusable:
            print("flags: CAN'T READ, " + u)
        print("flags: CAN'T READ the listing, %d reason(s), %d other problem(s)" % (
            len(unusable), len(bad)))
        return 2
    rand_s = "lib/random_rand_s.c"
    if kind in ("msvc", "mingw", "mingw-gcc") and rand_s not in seen[LIB]:
        bad.append("%s: %s not compiled on Windows" % (LIB, rand_s))
    if kind == "gnu" and rand_s in seen[LIB]:
        bad.append("%s: %s compiled outside Windows" % (LIB, rand_s))
    reader = "xmlwf/readfilemap.c" if kind in ("msvc", "mingw", "mingw-gcc") else "xmlwf/unixfilemap.c"
    want = {"lib/xcs.c", "xmlwf/xmlwf.c", "xmlwf/xmlfile.c", "xmlwf/codepage.c", reader}
    if seen[XMLWF] != want:
        bad.append("%s compiles %s, not %s" % (
            XMLWF, " ".join(sorted(seen[XMLWF])), " ".join(sorted(want))))
    if seen[LIB] != seen[TESTLIB]:
        bad.append("%s and %s compile different sources: %s" % (
            LIB, TESTLIB, " ".join(sorted(seen[LIB] ^ seen[TESTLIB]))))
    print("flags: %s; compiles: %s; by %s" % (
        kind, ", ".join("@libexpat%s %d" % (t, count[t]) for t in TARGETS),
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
    # Exit 1 means a setting is wrong, so an unexpected failure must not exit 1 as Python's default
    # does: a planted fault would count as caught.
    try:
        rc = main(sys.argv[1:])
    except Exception:
        import traceback
        traceback.print_exc(file=sys.stdout)
        print("flags: CAN'T READ the listing: flags.py failed")
        rc = 2
    sys.exit(rc)
