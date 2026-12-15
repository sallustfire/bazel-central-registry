#!/usr/bin/env python3
"""Fail unless one Windows compiler ran every C compile of HDF5's library and the probe's consumer.

    python3 -I compilers.py AQUERY_JSON KIND [LLVM_DIR]

AQUERY_JSON is `bazel aquery --include_param_files --output=jsonproto` of the CppCompile actions
of the probe consumer's programs and their dependencies. KIND is msvc or clang-cl:
- msvc: every compile's program is cl.exe;
- clang-cl: every compile's program is clang-cl.exe in LLVM_DIR's bin folder (the folder Bazel's
  clang-cl toolchain was given as BAZEL_LLVM), so that another clang-cl on the machine, or a fall
  back to the MSVC toolchain, fails.
At least one compile must belong to the hdf5 repository. Prints each program with its count.
Exit 0 when it holds, 1 when it doesn't, 2 when the listing holds no compile or can't be read.
"""
import collections
import json
import sys


def norm(path):
    return path.replace("\\", "/").lower()


def main(argv):
    if len(argv) not in (2, 3) or argv[1] not in ("msvc", "clang-cl"):
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    try:
        with open(argv[0], encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print("compilers: can't read %s: %s" % (argv[0], e))
        return 2
    kind = argv[1]
    want_name = "cl.exe" if kind == "msvc" else "clang-cl.exe"
    want_dir = norm(argv[2]).rstrip("/") + "/bin/" if kind == "clang-cl" and len(argv) == 3 else None
    if kind == "clang-cl" and not want_dir:
        print("compilers: clang-cl needs LLVM_DIR")
        return 2
    labels = {t["id"]: t["label"] for t in data.get("targets", [])}
    actions = data.get("actions", [])
    if not actions:
        print("compilers: FAIL, no compile in the listing")
        return 2
    progs = collections.Counter()
    bad, own = [], 0
    for a in actions:
        args = a.get("arguments") or []
        prog = args[0] if args else ""
        progs[prog] += 1
        label = labels.get(a.get("targetId"), "")
        if label.lstrip("@").split("//")[0].split("+")[0].split("~")[0] == "hdf5":
            own += 1
        p = norm(prog)
        ok = p.rsplit("/", 1)[-1] == want_name and (want_dir is None or p.startswith(want_dir))
        if not ok:
            bad.append("%s: %s" % (label or "?", prog or "(no program)"))
    for prog, n in sorted(progs.items()):
        print("  %d by %s" % (n, prog))
    if own == 0:
        print("compilers: FAIL, no compile of the hdf5 repository in the listing")
        return 1
    if bad:
        for line in bad[:20]:
            print("  not %s%s: %s" % (want_name, " in " + want_dir if want_dir else "", line))
        print("compilers: FAIL, %d of %d compiles not by %s" % (len(bad), len(actions), want_name))
        return 1
    print("compilers: OK, all %d compiles (%d of hdf5) by %s%s" % (
        len(actions), own, want_name, " from " + argv[2] if want_dir else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
