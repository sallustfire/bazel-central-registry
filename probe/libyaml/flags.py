#!/usr/bin/env python3
"""Fail unless libyaml's compiles, and those of code that uses it, carry the overlay's settings.

    python3 -I flags.py AQUERY_JSON KIND [LLVM_DIR]

AQUERY_JSON is `bazel aquery --features=-compiler_param_file --include_param_files
--output=jsonproto` of the C and C++ compiles under @libyaml//:yaml, @libyaml//tests:all and the
probe consumer's tests. With compiler_param_file off, Bazel lists cl.exe's arguments inline (Bazel
7.x and 9.x list no param file for a compile, even with --include_param_files). A compile that
still names an unlisted param file is reported, never skipped. KIND is the toolchain of the row:

- msvc: Microsoft's cl.exe, Bazel's default Windows toolchain. That toolchain already passes
  /D_CRT_SECURE_NO_WARNINGS to every compile (its default_compile_flags, in Bazel 7.2.1's own
  bazel_tools and in rules_cc's copy alike), so the overlay's own (CMake's MSVC define, private to
  the library, keyed on @rules_cc//cc/compiler:msvc-cl) shows as one more on each of the library's
  compiles than on any compile of the tests or the consumer. That count is how this check sees
  whether the overlay's select key matched this compiler;
- clang-cl: Visual Studio's clang-cl through Bazel's clang-cl toolchain. Every compile's program
  must be clang-cl.exe in LLVM_DIR's bin folder (the folder the toolchain was given as BAZEL_LLVM),
  so that a fall back to cl.exe, or another clang-cl on the machine, fails. The overlay keys
  _CRT_SECURE_NO_WARNINGS on @rules_cc//cc/compiler:clang-cl for the library's compiles alone,
  and it is counted as on cl.exe: one more on each of the library's compiles than on any compile
  of the tests or the consumer, whatever the toolchain itself passes;
- mingw: the llvm module's hermetic clang for x86_64-w64-windows-gnu (the MinGW-w64 ABI). No compile
  carries _CRT_SECURE_NO_WARNINGS: the overlay keys it on Microsoft's compilers, not on Windows;
- mingw-gcc: MSYS2's MinGW-w64 GCC through Bazel's own MinGW toolchain (compiler "mingw-gcc"), the
  floor row's: every compile's program is gcc or g++ in C:/msys64/mingw64/bin. No compile carries
  _CRT_SECURE_NO_WARNINGS, as under the hermetic clang;
- gnu: GCC or clang on Linux or macOS. No compile carries _CRT_SECURE_NO_WARNINGS.

For every kind: every compile, of the library, its tests and the consumer, carries
YAML_DECLARE_STATIC (else yaml.h marks the whole API __declspec(dllimport) for cl.exe and clang-cl,
and the library's definitions don't compile and a user's calls ask for DLL imports); only the
library's compiles carry the four YAML_VERSION_* defines; no compile of the library silences
warnings (-w or /w, as the registry's 0.2.5 build did); and the library compiles exactly the eight
src/*.c files of src/Makefile.am.

Only compiles in the target configuration count. Exit 0 when all hold, 1 when one doesn't, 2 on a
usage error or a listing it can't read: no compile of the library, of a test or of the consumer, or
a compile whose arguments are in a param file the listing doesn't expand. Every problem found prints
before any exit.
"""
import collections
import json
import os
import re
import sys

STATIC = "YAML_DECLARE_STATIC"
CRT = "_CRT_SECURE_NO_WARNINGS"
VERSION = ("YAML_VERSION_MAJOR", "YAML_VERSION_MINOR", "YAML_VERSION_PATCH", "YAML_VERSION_STRING")
SOURCES = {"src/%s.c" % s for s in
           ("api", "dumper", "emitter", "loader", "parser", "reader", "scanner", "writer")}
TRIPLE = "x86_64-w64-windows-gnu"
TOOLCHAIN_REPO = "llvm_toolchain_minimal"
# Bazel 7's mingw-gcc toolchain: <MSYS2 root from BAZEL_SH>/mingw64/bin, lower-cased.
GCC_DIR = "c:/msys64/mingw64/bin/"
LIB, TESTS, CONSUMER = "library", "tests", "consumer"


def classify(label):
    """(group, short name) for a target label, or None for a target this check doesn't read."""
    head, _, rest = label.lstrip("@").partition("//")
    repo = head.split("+")[0].split("~")[0]
    target = "//" + rest
    if repo == "libyaml" and target == "//:yaml":
        return LIB, target
    if repo == "libyaml" and target.startswith("//tests:"):
        return TESTS, target
    if repo in ("", "_main") and target.startswith("//:consumer_"):
        return CONSUMER, target
    return None


def define_count(args, name):
    """How many times NAME is defined with -D or /D (as one argument or two)."""
    n = 0
    for i, a in enumerate(args):
        for p in ("-D", "/D"):
            if a == p and i + 1 < len(args) and args[i + 1].split("=")[0] == name:
                n += 1
            elif a.startswith(p) and a[2:].split("=")[0] == name:
                n += 1
    return n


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
    if (len(argv) not in (2, 3) or argv[1] not in ("msvc", "clang-cl", "mingw", "mingw-gcc", "gnu")
            or (len(argv) == 3) != (argv[1] == "clang-cl")):
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    path, kind = argv[:2]
    llvm_bin = argv[2].replace("\\", "/").lower().rstrip("/") + "/bin/" if kind == "clang-cl" else None
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError) as e:
        print("flags: CAN'T READ the listing %s: %s" % (path, e))
        return 2
    cfg = {c["id"]: c for c in d.get("configuration", [])}
    tgt = {t["id"]: t["label"] for t in d.get("targets", [])}
    bad = []
    lib_sources = set()
    crt = collections.defaultdict(list)
    count = collections.Counter()
    targets = collections.defaultdict(set)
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
        where = classify(tgt[a["targetId"]])
        if where is None:
            continue
        group, target = where
        args = list(a.get("arguments") or [])
        listed = set()
        for pf in a.get("paramFiles", []):
            args += pf.get("arguments", [])
            listed.add(pf.get("execPath", "").replace("\\", "/"))
        hidden = [x for x in args if x.startswith("@") and x[1:].replace("\\", "/") not in listed]
        if hidden:
            unread[group] += 1
            unread_eg.setdefault(group, " ".join(args))
            continue
        src = source(args)
        if not src:
            bad.append("%s: a compile names no source file: %s" % (target, " ".join(args)))
            continue
        m = re.search(r"(?:^|/)libyaml[+~][^/]*/(.+)$", src)
        name = m.group(1) if m else src.rsplit("/", 1)[-1]
        count[group] += 1
        targets[group].add(target)
        tools[os.path.basename(args[0].replace("\\", "/")) if args else "?"] += 1
        what = "%s %s" % (target, name)
        ds = defines(args)
        if STATIC not in ds:
            bad.append("%s: no %s" % (what, STATIC))
        if group == LIB:
            lib_sources.add(name)
            missing = [v for v in VERSION if v not in ds]
            if missing:
                bad.append("%s: no %s" % (what, " ".join(missing)))
            if "-w" in args or "/w" in args:
                bad.append("%s: warnings silenced" % what)
        else:
            leaked = [v for v in VERSION if v in ds]
            if leaked:
                bad.append("%s: the library's private %s" % (what, " ".join(leaked)))
        crt[group == LIB].append((define_count(args, CRT), what))
        if kind in ("mingw", "mingw-gcc", "gnu") and CRT in ds:
            bad.append("%s: %s on a %s compiler" % (what, CRT, kind))
        if kind == "msvc":
            base = os.path.basename(args[0].replace("\\", "/")).lower() if args else ""
            if base != "cl.exe":
                bad.append("%s: not cl.exe: %s" % (what, args[0] if args else "?"))
        if kind == "clang-cl":
            prog = args[0].replace("\\", "/").lower() if args else ""
            if prog.rsplit("/", 1)[-1] != "clang-cl.exe" or not prog.startswith(llvm_bin):
                bad.append("%s: not clang-cl.exe in %s: %s" % (what, llvm_bin, args[0] if args else "?"))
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
    groups = (LIB, TESTS, CONSUMER)
    summary = ", ".join("%s %d" % (g, count[g]) for g in groups)
    unusable = []
    for g in groups:
        if unread[g]:
            unusable.append("%d compile(s) of the %s pass their arguments in a param file the "
                            "listing doesn't expand (aquery needs --features=-compiler_param_file), "
                            "e.g. %s" % (unread[g], g, unread_eg[g]))
        if not count[g] and not unread[g]:
            unusable.append("no compile of the %s in the listing" % g)
    if unusable:
        print("flags: %s; compiles read: %s; by %s" % (
            kind, summary, ", ".join("%s %d" % kv for kv in sorted(tools.items())) or "none"))
        print("flags: the listing holds %d action(s)%s" % (
            sum(listing.values()), "".join("\nflags:   %s: %d" % kv for kv in sorted(listing.items()))))
        for b in bad:
            print("flags: FAIL, " + b)
        for u in unusable:
            print("flags: CAN'T READ, " + u)
        print("flags: CAN'T READ the listing, %d reason(s), %d other problem(s)" % (
            len(unusable), len(bad)))
        return 2
    if kind in ("msvc", "clang-cl"):
        # The toolchain's own count, read from the compiles the overlay's define must not reach.
        base = max(n for n, _ in crt[False])
        for n, what in crt[True]:
            if n <= base:
                bad.append("%s: %s %d time(s), as on the tests' and the consumer's compiles (%d): "
                           "the overlay's own is missing on %s" % (what, CRT, n, base, kind))
        print("flags: %s: %d on the library's compiles, %d on the others'" % (
            CRT, min(n for n, _ in crt[True]), base))
    if lib_sources != SOURCES:
        bad.append("the library compiles %s, not src/Makefile.am's eight: missing %s, extra %s" % (
            " ".join(sorted(lib_sources)), " ".join(sorted(SOURCES - lib_sources)) or "none",
            " ".join(sorted(lib_sources - SOURCES)) or "none"))
    print("flags: %s; compiles: %s; by %s" % (
        kind, summary, ", ".join("%s %d" % kv for kv in sorted(tools.items()))))
    print("flags: targets: %s" % " ".join(sorted(t for g in groups for t in targets[g])))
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
