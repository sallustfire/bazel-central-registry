"""Fails unless MSYS2's MinGW-w64 GCC, through Bazel's own MinGW toolchain, ran every C and C++
compile of a `bazel aquery --output=jsonproto` listing.

Usage: gcc_compiles.py AQUERY_JSON --require REPO[,REPO...]

Counts compiles per repository and configuration (target or exec), prints the program each runs,
and exits 1 when any compile's program is not gcc or g++ from MSYS2's mingw64 tree
(C:/msys64/mingw64/bin, the tools Bazel 7's mingw-gcc toolchain names when BAZEL_SH is MSYS2's
bash), and so when Microsoft's cl.exe, clang-cl, the image's other GCC in C:/mingw64 or any other
compiler stood in; exits 2 when the listing holds no compile, can't be read, or has no compile of a
required repository in the target configuration. On a Windows runner the exec configuration is
Windows too, so its compiles (tools built for the build) must pass the same test.

It reads the JSON listing, not the text one, whose command-line form differs on Windows. Where an
action passes options in a parameter file, and the listing was made with --include_param_files,
the file's arguments count as the action's own.
"""
import collections
import json
import sys

# Bazel 7's windows_cc_configure.bzl: tool_path_prefix = <MSYS2 root from BAZEL_SH> + "mingw64",
# lower-cased, with forward slashes.
TOOL_DIR = "c:/msys64/mingw64/bin/"


def repo_of(label):
    head = label.split("//")[0].lstrip("@")
    return head.split("+")[0].split("~")[0] or "main"


def ours(prog):
    p = prog.replace("\\", "/").lower()
    if p.endswith(".exe"):
        p = p[:-4]
    return p in (TOOL_DIR + "gcc", TOOL_DIR + "g++")


def main():
    args = sys.argv[1:]
    if len(args) != 3 or args[1] != "--require":
        print("usage: gcc_compiles.py AQUERY_JSON --require REPO[,REPO...]")
        return 2
    required = [r for r in args[2].split(",") if r]
    try:
        with open(args[0], encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError) as e:
        print("gcc_compiles: CAN'T READ %s: %s" % (args[0], e))
        return 2
    cfg = {c["id"]: c for c in d.get("configuration", [])}
    tgt = {t["id"]: t["label"] for t in d.get("targets", [])}
    count = collections.Counter()
    progs = collections.Counter()
    bad = []
    n = 0
    for a in d.get("actions", []):
        if a.get("mnemonic") not in ("CppCompile", "CppModuleCompile"):
            continue
        n += 1
        c = cfg.get(a.get("configurationId"), {})
        where = "exec" if (c.get("isTool") or "-exec" in c.get("mnemonic", "")) else "target"
        label = tgt.get(a.get("targetId"), "?")
        argv = list(a.get("arguments") or [])
        prog = argv[0] if argv else "?"
        count[(repo_of(label), where)] += 1
        progs[(prog, where)] += 1
        if not ours(prog):
            bad.append("%s (%s): run by %s" % (label, where, prog))
    if n == 0:
        print("gcc_compiles: CAN'T READ, the listing holds no compile")
        return 2
    for (r, w), k in sorted(count.items()):
        print("  %d %s compiles of %s" % (k, w, r))
    for (p, w), k in sorted(progs.items()):
        print("  %d %s by %s" % (k, w, p))
    missing = [r for r in required if not count.get((r, "target"))]
    for b in bad[:40]:
        print("gcc_compiles: FAIL, " + b)
    if bad:
        print("gcc_compiles: FAIL, %d of %d compiles not by MSYS2's MinGW-w64 GCC" % (len(bad), n))
        return 1
    if missing:
        print("gcc_compiles: CAN'T READ, no target compile of %s" % ", ".join(missing))
        return 2
    print("gcc_compiles: OK, all %d compiles by MSYS2's MinGW-w64 GCC (%s)" % (
        n, ", ".join("%s %d" % (r, count[(r, "target")]) for r in required)))
    return 0


if __name__ == "__main__":
    try:
        rc = main()
    except Exception:
        import traceback
        traceback.print_exc(file=sys.stdout)
        print("gcc_compiles: CAN'T READ, the check itself failed")
        rc = 2
    sys.exit(rc)
