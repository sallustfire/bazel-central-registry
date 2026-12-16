"""cc_env.py AQUERY_JSON EXECROOT OUT_ENV: the compiler, flags and linker flags that a Bazel row's C
toolchain used, as shell assignments for upstream's configure (CC, CFLAGS, LDFLAGS, and AR, NM and
RANLIB where the toolchain has its own beside the compiler), so that configure's checks run with the
toolchain the module's own checks ran with.

AQUERY_JSON is `bazel aquery --include_param_files --output=jsonproto` of
mnemonic("CppCompile|CppLink", //:smoke) in the probe's consumer (a C program with no deps).
EXECROOT is `bazel info execution_root` there. Adapted from the HDF5 probe's cmake_toolchain.py
(ci-probe/hdf5-2.3.0-r9), which reads the same actions for CMake.

From the compile of smoke.c it keeps the program and the flags the toolchain gives every compile; it
drops what belongs to the one action (the source, -c, -o, dependency files, the target's include
paths, -frandom-seed, layering-check flags). From the link of //:smoke it keeps the link flags and
the toolchain's own runtime files, and drops the program's objects and -o. Relative paths into the
execution root (external/..., bazel-out/...), alone or after a flag such as --sysroot= or -L,
become absolute.

The compile flags go into CC itself, not CFLAGS: configure runs its preprocessor checks as
"$CC -E" with CPPFLAGS and no CFLAGS, and the target, the sysroot and the toolchain's include
folders must hold there too. CFLAGS is set empty, so configure doesn't add its own "-g -O2".
configure links with CC's flags and LDFLAGS together, where Bazel's link takes only the link flags.
One compile flag can't go to a link: -fstack-protector (and its -strong and -all forms) makes
clang's MinGW driver add -lssp_nonshared -lssp, which the hermetic toolchain doesn't ship, and a
later -fno-stack-protector doesn't take that back (the HDF5 probe's finding, clang 23.1.2,
MinGW.cpp). It changes the code a compile emits, not what a check finds, so it is left out of CC
and printed.

Every file in the execution root that the compiler's path or LDFLAGS names bare must exist: the
hermetic toolchain's link names the C++ runtime archives it builds (libc++.a, libc++abi.a and
libunwind.a under bazel-out), which exist only once //:smoke is built, not after an aquery alone.
configure would otherwise stop at "C compiler cannot create executables".

Prints the file. Exit 0 when written, 1 when an action is missing, the compiler is not an absolute
path or a named file is missing, 2 on a usage or read error.
"""
import json
import os
import shlex
import sys

SOURCES = (".c", ".cc", ".cpp", ".cxx")
DROP_WITH_NEXT = {"-o", "-MF", "-MT", "-MQ", "-iquote", "-I", "-include-pch"}
PATH_WITH_NEXT = {"-L", "-B", "--sysroot", "-resource-dir", "--ld-path", "-isystem", "-idirafter"}
MODULE_FLAGS = ("-fmodule-map-file=", "-fmodule-name=", "-fmodules-strict-decluse", "-fmodules-decluse",
                "-Wprivate-header")
DROP_ALONE = {"-c", "-MD", "-MMD"}
JOINED_PATH = ("-L", "-B", "-isystem", "-I", "-F", "-idirafter")
STACK_PROTECTOR = ("-fstack-protector", "-fstack-protector-strong", "-fstack-protector-all")


def norm(p):
    return p.replace("\\", "/")


def absolute(execroot, tok):
    t = norm(tok)
    for pre in ("external/", "bazel-out/"):
        if t.startswith(pre):
            return execroot + "/" + t
    if "=" in t:
        k, v = t.split("=", 1)
        if v.startswith(("external/", "bazel-out/")):
            return k + "=" + execroot + "/" + v
    for pre in JOINED_PATH:
        if t.startswith(pre) and len(t) > len(pre):
            v = t[len(pre):]
            if v.startswith(("external/", "bazel-out/")):
                return pre + execroot + "/" + v
    return tok


def ours(path):
    """A path of the consumer's own (".", bazel-out/<config>/bin and its non-external folders), not
    the toolchain's."""
    p = norm(path).rstrip("/")
    if p in (".", "bazel-out"):
        return True
    parts = p.split("/")
    return parts[0] == "bazel-out" and (len(parts) < 4 or parts[3] != "external")


def compile_flags(args, execroot):
    out, dropped = [], []
    it = list(args[1:])
    i = 0
    while i < len(it):
        a = it[i]
        if a in DROP_WITH_NEXT:
            i += 2
            continue
        if a in PATH_WITH_NEXT and i + 1 < len(it):
            if not (a == "-isystem" and ours(it[i + 1])):
                out += [a, absolute(execroot, it[i + 1])]
            i += 2
            continue
        if a in STACK_PROTECTOR:
            dropped.append(a)
        elif a in DROP_ALONE or a.startswith(("-I", "-iquote", "-frandom-seed=") + MODULE_FLAGS):
            pass
        elif a.startswith("-isystem") and ours(a[len("-isystem"):]):
            pass
        elif not a.startswith("-") and norm(a).endswith(SOURCES):
            pass
        else:
            out.append(absolute(execroot, a))
        i += 1
    return out, dropped


def link_flags(args, execroot):
    out = []
    it = list(args[1:])
    i = 0
    while i < len(it):
        a = it[i]
        if a == "-o":
            i += 2
            continue
        if a in PATH_WITH_NEXT and i + 1 < len(it):
            out += [a, absolute(execroot, it[i + 1])]
            i += 2
            continue
        if a in DROP_ALONE:
            pass
        elif not a.startswith("-") and ours(a):
            pass  # the consumer's own objects
        elif a.startswith("@"):
            pass  # a parameter file the listing did not expand: the target's own
        else:
            out.append(absolute(execroot, a))
        i += 1
    return out


def missing_files(args, execroot):
    """The files in the execution root that these arguments name bare (a program, an archive or
    an object, not a flag) and that don't exist. Search directories (-I, -L, ...) may be absent
    without harm, so they are not checked."""
    out = []
    for i, a in enumerate(args):
        if i and args[i - 1] in PATH_WITH_NEXT:
            continue
        a = norm(a)
        if a.startswith(execroot + "/") and not os.path.exists(a):
            out.append(a)
    return out


def args_of(action):
    args = list(action.get("arguments") or [])
    for pf in action.get("paramFiles") or []:
        name = "@" + pf.get("execPath", "")
        if name in args:
            k = args.index(name)
            args[k:k + 1] = pf.get("arguments") or []
    return args


def q(flags):
    return shlex.quote(" ".join(norm(f) for f in flags))


def main(argv):
    if len(argv) != 3:
        print("usage: cc_env.py AQUERY_JSON EXECROOT OUT_ENV")
        return 2
    try:
        with open(argv[0], encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print("cc_env: ERROR, can't read %s: %s" % (argv[0], e))
        return 2
    execroot = norm(argv[1]).rstrip("/")
    labels = {t["id"]: t["label"].lstrip("@") for t in data.get("targets", [])}
    found = {}
    for a in data.get("actions", []):
        if labels.get(a.get("targetId"), "") != "//:smoke":
            continue
        args = args_of(a)
        if args and a.get("mnemonic") in ("CppCompile", "CppLink"):
            found.setdefault(a["mnemonic"], args)
    missing = [m for m in ("CppCompile", "CppLink") if m not in found]
    if missing:
        print("cc_env: FAIL, no %s action of //:smoke" % " or ".join(missing))
        return 1
    prog = norm(absolute(execroot, found["CppCompile"][0]))
    if not (os.path.isabs(prog) or (len(prog) > 2 and prog[1] == ":")):
        print("cc_env: FAIL, the C compiler %s is not an absolute path" % prog)
        return 1
    cflags, dropped = compile_flags(found["CppCompile"], execroot)
    lflags = link_flags(found["CppLink"], execroot)
    gone = missing_files([prog] + lflags, execroot)
    if gone:
        for p in gone:
            print("cc_env: FAIL, the toolchain's flags name %s, which is not there (is //:smoke built?)" % p)
        return 1
    lines = ["# Written by the netcdf-c CI probe's cc_env.py from the Bazel row's own actions.",
             "export CC=%s" % q([prog] + cflags),
             "export CFLAGS=",
             "export LDFLAGS=%s" % q(lflags)]
    cdir = os.path.dirname(prog)
    for var, names in (("AR", ("llvm-ar",)), ("NM", ("llvm-nm",)), ("RANLIB", ("llvm-ranlib",))):
        for n in names:
            for p in (os.path.join(cdir, n + ".exe"), os.path.join(cdir, n)):
                if os.path.exists(p):
                    lines.append("export %s=%s" % (var, shlex.quote(norm(p))))
                    break
            else:
                continue
            break
    with open(argv[2], "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    if dropped:
        print("cc_env: left out of CC, as compile-only: %s" % " ".join(dropped))
    print("cc_env: OK, %s" % argv[2])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
