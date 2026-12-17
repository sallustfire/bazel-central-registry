#!/usr/bin/env python3
"""Fail unless libexpat's compiles carry the settings the overlay gives this toolchain.

    python3 -I flags.py AQUERY_JSON KIND BASE

AQUERY_JSON is `bazel aquery --features=-compiler_param_file --include_param_files
--output=jsonproto` of the C compiles under @libexpat//:libexpat, @libexpat//tests:runtests and
@libexpat//xmlwf:xmlwf.
Bazel's cl.exe toolchain (rules_cc's msvc_x64) enables compiler_param_file, so a compile passes
cl.exe only "@<object>.params"; Bazel 7.4.0 and 9.3.3 list no param file for a C++ compile, even
with --include_param_files, so the listing shows neither source nor settings (Bazel 10.0.0rc4
expands it). With the feature off the same arguments are listed inline. A compile that still names
an unlisted param file is reported, never skipped.

The overlay's two GNU flags reach a compile through a flags file, not on the command line: the
module's autoconf_copts rule (:copts) writes the flags whose build-time check passed, one a line, to
bazel-out/<cfg>/bin/external/libexpat+/copts.copts, and each compile names it as @<that path>, a
response file the compiler reads. BASE is the folder where the build ran (a consumer), whose
bazel-out link resolves those paths: the file is read there, and its flags count as the compile's
own. It must have been built (by a build of the same targets with the same options) before this
runs. A flags file that can't be read is reported, never skipped. From BASE this also reads what the
checks answered: each flag check's result, and the link check of mmap and munmap
(expat_cv_func_mmap) that picks xmlwf's file reader. xmlwf compiles a copy of each reader, and the
copy that the check doesn't pick starts with "#if 0", so it compiles to nothing.

KIND is the toolchain the row runs:

- msvc: Microsoft's cl.exe, Bazel's default Windows toolchain. Every compile of the module carries
  XML_STATIC (else expat_external.h declares the API __declspec(dllimport) and a dependent's link
  fails), neither GNU flag (cl.exe only warns about them, D9002, so a build would not show it) and
  no flags file (cl.exe gets its arguments in Bazel's own param file, and doesn't read a response
  file named inside one); the library compiles lib/random_rand_s.c, its Windows entropy source;
- mingw: the llvm module's hermetic clang for x86_64-w64-windows-gnu (the MinGW-w64 ABI). Every
  compile carries XML_STATIC and both GNU flags through the flags file (the overlay keys them on
  the compiler, not on the operating system), and the library compiles lib/random_rand_s.c;
- mingw-gcc: MSYS2's MinGW-w64 GCC through Bazel's own MinGW toolchain (compiler "mingw-gcc"), the
  floor row's. The same settings as mingw, and every compile's program is gcc or g++ in
  C:/msys64/mingw64/bin;
- gnu: GCC or Clang on Linux or macOS. Every compile carries both GNU flags through the flags file
  and no XML_STATIC, and lib/random_rand_s.c is not compiled.

For every kind: :libexpat carries no XML_TESTING, while :testpat and the tests carry it on every
compile; :libexpat and :testpat compile the same sources. The GNU flags are configure's AM_CFLAGS
-fexceptions and -fno-strict-aliasing.

xmlwf, upstream's checker program, takes the same settings as the library, and no XML_TESTING. It
compiles its own copy of lib/xcs.c, as xmlwf/Makefile.am does, and both file readers' copies, of
which one is picked: on Windows (msvc, mingw, mingw-gcc) the mmap check must fail and the copy of
xmlwf/readfilemap.c is picked, as configure picks under MinGW and CMake everywhere; elsewhere the
check must pass and the copy of xmlwf/unixfilemap.c is picked, as configure picks where mmap works.
With cl.exe (msvc) every xmlwf compile defines WIN32: xmlwf.c includes <unistd.h> unless WIN32 is defined, cl.exe predefines only _WIN32,
and upstream's CMake adds /DWIN32. With mingw, mingw-gcc and gnu no compile of xmlwf is given WIN32 (MinGW's
compilers predefine it themselves), and for every kind no compile of the library or its tests is.

Only compiles in the target configuration count; the exec configuration builds
rules_cc_autoconf's own tools and the overlay's copts_gen (the flags file's writer), whose compiles
are only counted and shown. Exit 0 when all hold, 1 when one doesn't, 2 on a usage error or a
listing it can't read: no compile of one of the four targets, or a compile whose arguments are in
a param file the listing doesn't expand, or a flags file or check result that can't be read. Every
problem found prints before any exit.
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
# The flags file autoconf_copts writes, as a compile names it (after the "@").
FLAGS_FILE = re.compile(r"(?:^|/)bazel-out/[^/]+/bin/external/libexpat[+~][^/]*/copts\.copts$")
READERS = ("xmlwf/readfilemap.c", "xmlwf/unixfilemap.c")


def read_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def check_result(path):
    """A rules_cc_autoconf result file: "yes" or "no" by its success, or None if unreadable."""
    try:
        r = read_json(path)
    except (OSError, ValueError):
        return None
    return "yes" if r.get("success") is True else "no"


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
    if len(argv) != 3 or argv[1] not in ("msvc", "mingw", "mingw-gcc", "gnu"):
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    path, kind, build_dir = argv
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
    flags_files = {}  # path as named -> its flags, or None if it can't be read
    named = collections.Counter()
    copies = {}  # reader -> its copy's path as compiled
    exec_tools = collections.Counter()
    for a in d.get("actions", []):
        c = cfg[a["configurationId"]]
        listing["%s %s%s" % (tgt[a["targetId"]], c.get("mnemonic", "?"),
                             " (tool)" if c.get("isTool") else "")] += 1
        if c.get("isTool") or "-exec" in c.get("mnemonic", ""):
            repo, target = repo_and_target(tgt[a["targetId"]])
            if repo == "libexpat" and target.startswith("//autoconf/private/copts_gen:"):
                prog = (a.get("arguments") or ["?"])[0].replace("\\", "/")
                exec_tools["%s (%s)" % (os.path.basename(prog), c.get("mnemonic", "?"))] += 1
            continue
        repo, target = repo_and_target(tgt[a["targetId"]])
        if repo != "libexpat" or target not in TARGETS:
            continue
        args = list(a.get("arguments") or [])
        listed = set()
        for pf in a.get("paramFiles", []):
            args += pf.get("arguments", [])
            listed.add(pf.get("execPath", "").replace("\\", "/"))
        # The flags file: read, and its flags taken as the compile's own.
        files = [x for x in args if x.startswith("@") and FLAGS_FILE.search(x[1:].replace("\\", "/"))]
        for x in files:
            fp = x[1:].replace("\\", "/")
            if fp not in flags_files:
                try:
                    with open(os.path.join(build_dir, fp), encoding="utf-8") as f:
                        flags_files[fp] = [ln.strip() for ln in f.read().splitlines() if ln.strip()]
                except OSError as e:
                    print("flags: can't read the flags file %s under %s: %s" % (fp, build_dir, e))
                    flags_files[fp] = None
        args = [y for x in args for y in ([x] if x not in files else (flags_files[x[1:].replace("\\", "/")] or []))]
        if files:
            named[target] += 1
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
        if target == XMLWF and name in READERS:
            copies[name] = src
        count[target] += 1
        tools[os.path.basename(args[0].replace("\\", "/")) if args else "?"] += 1
        what = "%s %s" % (target, name)
        ds = defines(args)
        has = set(args)
        if kind in ("msvc", "mingw", "mingw-gcc") and "XML_STATIC" not in ds:
            bad.append("%s: no XML_STATIC" % what)
        if kind == "gnu" and "XML_STATIC" in ds:
            bad.append("%s: XML_STATIC outside Windows" % what)
        if kind == "msvc" and files:
            bad.append("%s: names the flags file %s, under cl.exe" % (what, files[0][1:]))
        if kind in ("mingw", "mingw-gcc", "gnu") and not files:
            bad.append("%s: names no flags file" % what)
        if len(files) > 1:
            bad.append("%s: names %d flags files" % (what, len(files)))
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
            pname = prog.rsplit("/", 1)[-1].lower()
            if pname.endswith(".exe"):
                pname = pname[:-4]
            if pname not in ("clang", "clang++") or TOOLCHAIN_REPO not in prog:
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
    for fp, flags in sorted(flags_files.items()):
        if flags is None:
            unusable.append("the flags file %s can't be read under %s (built?)" % (fp, build_dir))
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
    want = {"lib/xcs.c", "xmlwf/xmlwf.c", "xmlwf/xmlfile.c", "xmlwf/codepage.c"} | set(READERS)
    # Which reader's copy is live: the other starts with "#if 0" (autoconf_srcs).
    picked = []
    for r in READERS:
        if r not in copies:
            continue
        try:
            with open(os.path.join(build_dir, copies[r]), encoding="utf-8", errors="replace") as f:
                first = f.readline().strip()
        except OSError as e:
            print("flags: CAN'T READ xmlwf's copy %s under %s: %s" % (copies[r], build_dir, e))
            return 2
        print("flags: xmlwf's copy of %s starts: %s" % (r, first[:60]))
        if not first.startswith("#if 0"):
            picked.append(r)
    if picked != [reader]:
        bad.append("%s picks %s, not %s" % (XMLWF, " and ".join(picked) or "no reader", reader))
    # What the checks answered, read beside the copies (bazel-out/<cfg>/bin/external/libexpat+/).
    if copies:
        top = os.path.join(build_dir, next(iter(copies.values())).rsplit("/xmlwf/", 1)[0])
        mmap = check_result(os.path.join(top, "configure", "expat_cv_func_mmap.result.cache.json"))
        if mmap is None:
            print("flags: CAN'T READ the mmap check's result under %s/configure (built?)" % top)
            return 2
        want_mmap = "no" if kind in ("msvc", "mingw", "mingw-gcc") else "yes"
        print("flags: the mmap link check (expat_cv_func_mmap): %s" % mmap)
        if mmap != want_mmap:
            bad.append("the mmap link check says %s, not %s on %s" % (mmap, want_mmap, kind))
        for flag in GNU_FLAGS:
            check = "flag_" + re.sub(r"[^A-Za-z0-9]", "_", flag)
            res = check_result(os.path.join(top, "flag_checks", check + ".result.cache.json"))
            print("flags: the check of %s: %s" % (flag, res or "none run"))
    for fp, flags in sorted(flags_files.items()):
        print("flags: the flags file %s holds: %s" % (fp, " ".join(flags) or "(nothing)"))
    print("flags: compiles that name the flags file: %s" % (
        ", ".join("@libexpat%s %d" % (t, named[t]) for t in TARGETS)))
    print("flags: copts_gen.cc compiled for the exec platform by: %s" % (
        ", ".join("%s %d" % kv for kv in sorted(exec_tools.items())) or "no compile listed"))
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
