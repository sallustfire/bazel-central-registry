"""cmake_toolchain.py AQUERY_JSON EXECROOT OUT_CMAKE: a CMake toolchain file for the compiler, flags and
linker that a Bazel row's C and C++ toolchain used, so that upstream's own CMake configure runs its
checks with that same toolchain.

AQUERY_JSON is `bazel aquery --include_param_files --output=jsonproto` of
mnemonic("CppCompile|CppLink|CppArchive", deps(//:smoke + //:smoke_cc)) in the probe's consumer.
EXECROOT is `bazel info execution_root` there. From it this takes:
- the compile of smoke.c (target //:smoke) and of smoke_cc.cc (target //:smoke_cc): the program,
  and the flags the toolchain gives every compile;
- the link of //:smoke and of //:smoke_cc: their flags;
- one archive action of the hdf5 repository: its program, for CMAKE_AR.
It drops what belongs to the one action rather than to the toolchain: the source, -c, outputs,
dependency files, include paths of the target and its deps (-I, -iquote, and -isystem of the main
repository or the hdf5 repository), HDF5's public defines (the toolchain's own -D and -U stay),
layering-check flags, -frandom-seed, the link's inputs of the main repository and the hdf5
repository (a runtime file of the toolchain's own repository stays), and any parameter file the
listing left unexpanded (the target's own, such as HDF5's link libraries). Relative paths into the execution root (external/..., bazel-out/...), alone or after a flag
such as --sysroot= or -L, become absolute. --target goes to CMAKE_<LANG>_COMPILER_TARGET. An
llvm-windres or llvm-rc beside the C compiler becomes CMAKE_RC_COMPILER.

The compile flags go into CMake's compile rule (CMAKE_<LANG>_COMPILE_OBJECT), ahead of CMake's own
<FLAGS>, and not into CMAKE_<LANG>_FLAGS: CMake passes CMAKE_<LANG>_FLAGS to every link as well,
where Bazel's links take only the link flags. So each check compiles with Bazel's compile flags and
links with Bazel's link flags, as a Bazel action does. A compile-only flag on CMake's link line can
change the link: -fstack-protector makes clang's MinGW driver add -lssp_nonshared -lssp, which the
hermetic toolchain doesn't ship, and a later -fno-stack-protector doesn't take that back (clang
23.1.2, MinGW.cpp). And the toolchain's flags stay when a script empties CMAKE_C_FLAGS, as HDF5's
_Float16 checks do ("without CMAKE_C_FLAGS"), as they would for a compiler with those settings
built in.

It writes no CMAKE_SYSTEM_NAME: the configure runs on the machine it targets, as the Bazel row's
tests do, so CMake may run what its checks build (try_run), as a native configure does.
Used for the MinGW row with the llvm module's hermetic clang, whose compiler, sysroot and linker live
only inside Bazel's output base. Prints the file. Exit 0 when written, 1 when an action is missing or
a program path is not absolute, 2 on a usage or read error.
"""
import json
import os
import sys

SOURCES = (".c", ".cc", ".cpp", ".cxx")
INPUTS = (".o", ".obj", ".a", ".lib", ".lo", ".res", ".so", ".dll", ".dylib", ".def")
DROP_WITH_NEXT = {"-o", "-MF", "-MT", "-MQ", "-iquote", "-I", "-include-pch"}
# Path flags whose value may come as the next argument.
PATH_WITH_NEXT = {"-L", "-B", "--sysroot", "-resource-dir", "--ld-path"}
# HDF5's public defines (the Linux feature macros and the DLL switch): the target's, not the
# toolchain's. Every other -D or -U of the consumer's compile is the toolchain's and is kept, so that
# CMake's checks see the same system headers as rules_cc_autoconf's.
HDF5_DEFINES = {"_GNU_SOURCE", "_POSIX_C_SOURCE", "_LARGEFILE_SOURCE", "_FILE_OFFSET_BITS",
                "H5_BUILT_AS_DYNAMIC_LIB"}
# Layering-check flags name the consumer's own module maps; CMake's test programs have none.
MODULE_FLAGS = ("-fmodule-map-file=", "-fmodule-name=", "-fmodules-strict-decluse", "-fmodules-decluse",
                "-Wprivate-header")
DROP_ALONE = {"-c", "-MD", "-MMD", "-Wl,-whole-archive", "-Wl,--whole-archive", "-Wl,-no-whole-archive",
              "-Wl,--no-whole-archive", "-Wl,--start-lib", "-Wl,--end-lib"}
JOINED_PATH = ("-L", "-B", "-isystem", "-I", "-F")


def norm(p):
    return p.replace("\\", "/")


def absolute(execroot, tok):
    t = norm(tok)
    for pre in ("external/", "bazel-out/"):
        if t.startswith(pre):
            return execroot + "/" + t
    if "=" in t:
        k, v = t.split("=", 1)
        if v.startswith("external/") or v.startswith("bazel-out/"):
            return k + "=" + execroot + "/" + v
    for pre in JOINED_PATH:
        if t.startswith(pre) and len(t) > len(pre):
            v = t[len(pre):]
            if v.startswith("external/") or v.startswith("bazel-out/"):
                return pre + execroot + "/" + v
    return tok


def ours(path):
    """A path of the target or of HDF5 rather than the toolchain's: the main repository's own
    (".", bazel-out/<config>/bin and its non-external folders) or the hdf5 repository's. A
    generated folder of another repository (bazel-out/<config>/bin/external/<repo>/..., such as a
    toolchain's generated headers or runtimes) is the toolchain's and is kept."""
    p = norm(path).rstrip("/")
    if p in (".", "bazel-out"):
        return True
    parts = p.split("/")
    if parts[0] == "external":
        repo = parts[1] if len(parts) > 1 else ""
    elif parts[0] == "bazel-out":
        if len(parts) < 4 or parts[3] != "external":
            return True
        repo = parts[4] if len(parts) > 4 else ""
    else:
        return False
    return repo.split("+")[0].split("~")[0] == "hdf5"


def define_name(flag):
    return flag[2:].split("=", 1)[0]


def compile_flags(args, execroot):
    out, target, skip = [], None, False
    it = list(args[1:])
    i = 0
    while i < len(it):
        a = it[i]
        if a in DROP_WITH_NEXT:
            i += 2
            continue
        if a in ("-D", "-U") and i + 1 < len(it):
            if define_name("-D" + it[i + 1]) not in HDF5_DEFINES:
                out += [a, it[i + 1]]
            i += 2
            continue
        if a in PATH_WITH_NEXT and i + 1 < len(it):
            out += [a, absolute(execroot, it[i + 1])]
            i += 2
            continue
        if a == "-isystem" and i + 1 < len(it):
            if not ours(it[i + 1]):
                out += [a, absolute(execroot, it[i + 1])]
            i += 2
            continue
        if a in ("-target", "--target") and i + 1 < len(it):
            target = it[i + 1]
            i += 2
            continue
        if a.startswith("--target="):
            target = a.split("=", 1)[1]
        elif a.startswith(("-D", "-U")):
            if define_name(a) not in HDF5_DEFINES:
                out.append(a)
        elif a in DROP_ALONE or a.startswith(("-I", "-iquote", "-frandom-seed=") + MODULE_FLAGS):
            pass
        elif a.startswith("-isystem") and ours(a[len("-isystem"):]):
            pass
        elif not a.startswith("-") and norm(a).endswith(SOURCES):
            pass
        else:
            out.append(absolute(execroot, a))
        i += 1
    return out, target


def link_flags(args, execroot):
    out, target = [], None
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
        if a in ("-target", "--target") and i + 1 < len(it):
            target = it[i + 1]
            i += 2
            continue
        if a.startswith("--target="):
            target = a.split("=", 1)[1]
        elif a in DROP_ALONE:
            pass
        elif not a.startswith("-") and ours(a):
            # The consumer's objects and HDF5's archives. A file of another repository (a
            # toolchain's start files or runtime libraries) is the toolchain's, and stays.
            pass
        elif not a.startswith("-") and norm(a).endswith(INPUTS) and not norm(a).startswith(("external/", "bazel-out/")):
            pass
        elif a.startswith("@"):
            # A parameter file the listing did not expand is the target's own (HDF5's link_libs.flags,
            # its link libraries), not the toolchain's.
            pass
        else:
            out.append(absolute(execroot, a))
        i += 1
    return out, target


def args_of(action, params):
    args = list(action.get("arguments") or [])
    # With --include_param_files, a parameter file's arguments stand in for its @file argument.
    for pf in action.get("paramFiles") or []:
        name = "@" + pf.get("execPath", "")
        if name in args:
            k = args.index(name)
            args[k:k + 1] = pf.get("arguments") or []
    return args


def cmake_list(flags):
    return " ".join(f.replace("\\", "/").replace('"', '\\"') for f in flags)


def main(argv):
    if len(argv) != 3:
        print("usage: cmake_toolchain.py AQUERY_JSON EXECROOT OUT_CMAKE")
        return 2
    try:
        with open(argv[0], encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print("cmake_toolchain: ERROR, can't read %s: %s" % (argv[0], e))
        return 2
    execroot = norm(argv[1]).rstrip("/")
    labels = {t["id"]: t["label"].lstrip("@") for t in data.get("targets", [])}
    artifacts = {a["id"]: a.get("pathFragmentId") for a in data.get("artifacts", [])}
    frags = {p["id"]: (p.get("label"), p.get("parentId")) for p in data.get("pathFragments", [])}

    def path(aid):
        parts, fid = [], artifacts.get(aid)
        while fid:
            label, fid = frags[fid]
            parts.append(label)
        return "/".join(reversed(parts))

    found = {}
    for a in data.get("actions", []):
        label, mn = labels.get(a.get("targetId"), ""), a.get("mnemonic")
        args = args_of(a, None)
        if not args:
            continue
        if mn == "CppCompile" and label in ("//:smoke", "//:smoke_cc"):
            srcs = [path(i) for i in a.get("primaryInputs", [])] or [x for x in args if norm(x).endswith(SOURCES)]
            lang = "C" if any(norm(s).endswith("smoke.c") for s in srcs) else "CXX"
            found.setdefault(("compile", lang), args)
        elif mn == "CppLink" and label in ("//:smoke", "//:smoke_cc"):
            found.setdefault(("link", "C" if label == "//:smoke" else "CXX"), args)
        elif mn == "CppArchive" and label.split("//")[0].split("+")[0].split("~")[0] == "hdf5":
            found.setdefault(("archive", ""), args)
    missing = [k for k in (("compile", "C"), ("compile", "CXX"), ("link", "C"), ("link", "CXX")) if k not in found]
    if missing:
        print("cmake_toolchain: FAIL, no action for %s" % ", ".join("%s %s" % k for k in missing))
        return 1
    lines = ["# Written by the HDF5 CI probe's cmake_toolchain.py from the Bazel row's own actions."]
    targets = set()
    for lang in ("C", "CXX"):
        args = found[("compile", lang)]
        prog = absolute(execroot, args[0])
        if not os.path.isabs(prog) and not (len(prog) > 2 and prog[1] == ":"):
            print("cmake_toolchain: FAIL, the %s compiler %s is not an absolute path" % (lang, prog))
            return 1
        flags, target = compile_flags(args, execroot)
        lflags, ltarget = link_flags(found[("link", lang)], execroot)
        targets |= {t for t in (target, ltarget) if t}
        lines.append('set(CMAKE_%s_COMPILER "%s")' % (lang, norm(prog)))
        if target:
            lines.append('set(CMAKE_%s_COMPILER_TARGET "%s")' % (lang, target))
        # CMakeCInformation.cmake's and CMakeCXXInformation.cmake's default rule, with the toolchain's
        # compile flags before <FLAGS>, where CMAKE_<LANG>_FLAGS would have put them.
        lines.append('set(CMAKE_%s_COMPILE_OBJECT "<CMAKE_%s_COMPILER> <DEFINES> <INCLUDES> %s <FLAGS> -o <OBJECT> -c <SOURCE>")'
                     % (lang, lang, cmake_list(flags)))
        if lang == "C":
            lines.append('set(CMAKE_EXE_LINKER_FLAGS_INIT "%s")' % cmake_list(lflags))
            c_link = lflags
        else:
            extra = [x for x in lflags if x not in c_link]
            # The C++ link's own additions (its C++ runtime), after CMake's standard libraries.
            if extra:
                lines.append('set(CMAKE_CXX_STANDARD_LIBRARIES "%s" CACHE STRING "")' % cmake_list(extra))
    # CMake's Windows-GNU platform enables the RC language and looks for windres; take the
    # toolchain's own, beside its clang, where there is one.
    cdir = os.path.dirname(norm(absolute(execroot, found[("compile", "C")][0])))
    for rc in ("llvm-windres.exe", "llvm-windres", "llvm-rc.exe", "llvm-rc"):
        if os.path.exists(os.path.join(cdir, rc)):
            lines.append('set(CMAKE_RC_COMPILER "%s/%s")' % (cdir, rc))
            break
    if ("archive", "") in found:
        lines.append('set(CMAKE_AR "%s" CACHE FILEPATH "")' % norm(absolute(execroot, found[("archive", "")][0])))
    if len(targets) > 1:
        print("cmake_toolchain: FAIL, the actions name more than one target: %s" % ", ".join(sorted(targets)))
        return 1
    with open(argv[2], "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    print("cmake_toolchain: OK, %s" % argv[2])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
