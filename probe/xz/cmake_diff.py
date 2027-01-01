#!/usr/bin/env python3
"""Compare a rendered xz config.h with the definitions upstream's CMake gives xz under MSVC.

    python3 -I cmake_diff.py <rendered config.h> <config.h.in> <project.vcxproj> [<project.vcxproj> ...]
                             [--config Release] [--cc CL]

Upstream's MSVC build writes no config.h: CMake passes each result as a definition on the compiler
command line, which the Visual Studio generator records per configuration in each project file's
PreprocessorDefinitions. Some go to every target, some to liblzma alone, and some to the programs
alone (ASSUME_RAM and HAVE__FUTIME to xz, HAVE_MBRTOWC to each program, __GETOPT_PREFIX through
libgnu to each program). The module renders one header for the library and the programs, so the
CMake side is the union over the project files given: liblzma's and each program's. Two projects
that give one name different values are a difference in themselves.

The rendered side is read as the compiler reads it. Upstream's template keeps WORDS_BIGENDIAN
inside #if AC_APPLE_UNIVERSAL_BUILD and the system extension macros inside #ifndef guards, so a
scan of #define lines is not what the compiler sees. cl.exe has no -dM, so each of the template's
names is tested with #ifdef in a file that includes the header, and expanded, by the compiler's
own preprocessor (CL /E, or CC -E for a GNU-style driver); a name the compiler predefines counts
only where the header changes it. This follows config_diff.py, which runs both headers through
CC -E -dM for the macOS check.

Only names that config.h.in leaves a slot for are compared, so the definitions that CMake adds for
other reasons (TUKLIB_SYMBOL_PREFIX, DLL_EXPORT, LZMADEC, the Windows SDK's own) stay out. Values
are compared token by token, with CMake's bare NAME meaning NAME=1, as cl.exe reads /DNAME.

Allowed differences, each named, and nothing else:
- config_diff.UNUSED: must be undefined in the rendering, whatever CMake says;
- CONFIGURE_ONLY: names configure writes and CMake doesn't, which the rendering may define, with
  configure's value exactly, where CMake leaves them undefined;
- MSVC_SKIPPED_EXTENSIONS: the system extension macros, which the rendering defines as
  AC_USE_SYSTEM_EXTENSIONS does, and upstream's CMake skips under MSVC (tuklib_common.cmake's
  tuklib_use_system_extensions is wrapped in if(NOT MSVC)); allowed, as 1 exactly, where CMake
  leaves them undefined.
Where CMake does define one of these, the plain comparison applies.

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 when an input is empty
or unusable (no template names, no definitions, a preprocessor that fails or answers for no name).
"""
import argparse
import importlib.util
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

# Under python3 -I the script's own folder is not on sys.path, so config_diff.py, its neighbour,
# is loaded by its path.
_spec = importlib.util.spec_from_file_location(
    "config_diff", os.path.join(os.path.dirname(os.path.abspath(__file__)), "config_diff.py"))
_config_diff = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_config_diff)
UNUSED = _config_diff.UNUSED

# Names configure writes from AC_INIT and AC_CHECK_SIZEOF, and upstream's CMake does not pass to
# any target with NLS off. In the 5.8.5 sources: PACKAGE_STRING, PACKAGE_TARNAME and
# PACKAGE_VERSION are read by no .c or .h file; VERSION appears only inside a string literal in
# src/xz/message.c; PACKAGE is passed to tuklib_gettext_init, which does nothing without
# ENABLE_NLS (CMake passes PACKAGE only with NLS on); SIZEOF_SIZE_T is read by src/common/sysdefs.h
# only when SIZE_MAX is missing, and MSVC's stdint.h has SIZE_MAX. The values are configure's for
# xz 5.8.5 on x64, the probe's only Windows target.
CONFIGURE_ONLY = {
    "PACKAGE": '"xz"',
    "PACKAGE_STRING": '"XZ Utils 5.8.5"',
    "PACKAGE_TARNAME": '"xz"',
    "PACKAGE_VERSION": '"5.8.5"',
    "VERSION": '"5.8.5"',
    "SIZEOF_SIZE_T": "8",
}

# AC_USE_SYSTEM_EXTENSIONS's names that the rendering sets on this platform (the overlay's
# _SYSTEM_EXTENSIONS list), each one. Upstream's CMake sets none of them under MSVC. No .c or .h
# file of the 5.8.5 tarball's src/ or lib/ reads any of them; the module keeps them, as configure
# sets them.
MSVC_SKIPPED_EXTENSIONS = {name: "1" for name in """
    _ALL_SOURCE _COSMO_SOURCE _DARWIN_C_SOURCE _GNU_SOURCE _HPUX_ALT_XOPEN_SOCKET_API
    _NETBSD_SOURCE _OPENBSD_SOURCE _POSIX_PTHREAD_SEMANTICS _TANDEM_SOURCE __EXTENSIONS__
    __STDC_WANT_IEC_60559_ATTRIBS_EXT__ __STDC_WANT_IEC_60559_BFP_EXT__
    __STDC_WANT_IEC_60559_DFP_EXT__ __STDC_WANT_IEC_60559_EXT__ __STDC_WANT_IEC_60559_FUNCS_EXT__
    __STDC_WANT_IEC_60559_TYPES_EXT__ __STDC_WANT_LIB_EXT2__ __STDC_WANT_MATH_SPEC_FUNCS__
    """.split()}

KNOWN = {**CONFIGURE_ONLY, **MSVC_SKIPPED_EXTENSIONS}
WHY = {**{n: "configure-only name" for n in CONFIGURE_ONLY},
       **{n: "system extension, which upstream's CMake skips under MSVC" for n in MSVC_SKIPPED_EXTENSIONS}}

MARK, END = "xz_cmake_diff_probe", "xz_cmake_diff_end"


def tokens(value):
    """A C token sequence, so that spacing the preprocessor adds or drops doesn't count."""
    return tuple(re.findall(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\w+|\S', value))


def show_tokens(t):
    return " ".join(t)


def template_names(path):
    return set(re.findall(r"^\s*#\s*undef\s+(\w+)", open(path).read(), re.M))


def preprocess_command(cc, path):
    base = os.path.basename(cc).lower()
    if base in ("cl", "cl.exe", "clang-cl", "clang-cl.exe"):
        return [cc, "/nologo", "/E", path]
    return [cc, "-E", "-x", "c", path]


def probe(cc, names, header):
    """{name: token tuple} for each name defined after including header (None: no include)."""
    with tempfile.TemporaryDirectory() as tmp:
        src = os.path.join(tmp, "probe.c")
        with open(src, "w") as f:
            if header is not None:
                # Forward slashes: cl.exe accepts them, and a backslash in an #include is
                # implementation-defined.
                f.write('#include "%s"\n' % os.path.abspath(header).replace("\\", "/"))
            for n in sorted(names):
                f.write(f"#ifdef {n}\n{MARK} \"{n}\" 1 = {n} {END}\n#else\n{MARK} \"{n}\" 0 = {END}\n#endif\n")
        try:
            run = subprocess.run(preprocess_command(cc, src), capture_output=True, text=True)
        except OSError as e:
            print(f"cmake_diff: can't run the preprocessor {cc}: {e}")
            sys.exit(2)
    if run.returncode != 0:
        sys.stderr.write(run.stderr)
        print(f"cmake_diff: the preprocessor {cc} failed (exit {run.returncode})")
        sys.exit(2)
    seen, out = set(), {}
    for line in run.stdout.splitlines():
        m = re.search(MARK + r'\s*"(\w+)"\s*([01])\s*=(.*)' + END + r"\s*$", line)
        if not m:
            continue
        seen.add(m.group(1))
        if m.group(2) == "1":
            out[m.group(1)] = tokens(m.group(3))
    if seen != set(names):
        print(f"cmake_diff: the preprocessor {cc} answered for {len(seen)} of {len(names)} names")
        sys.exit(2)
    return out


def rendered(cc, names, path):
    base = probe(cc, names, None)
    full = probe(cc, names, path)
    return {n: v for n, v in full.items() if base.get(n) != v}


def cmake(path, config):
    root = ET.parse(path).getroot()
    ns = {"m": root.tag.split("}")[0].strip("{")}
    for group in root.findall("m:ItemDefinitionGroup", ns):
        if config not in (group.get("Condition") or ""):
            continue
        node = group.find("m:ClCompile/m:PreprocessorDefinitions", ns)
        if node is None or not node.text:
            continue
        out = {}
        for item in node.text.split(";"):
            item = item.strip()
            if not item or item.startswith("%("):
                continue
            name, eq, value = item.partition("=")
            # Kept as the C token CMake passes, quotes included (PACKAGE_NAME="XZ Utils"); cl.exe
            # reads /DNAME as NAME=1, and /DNAME= as defined empty.
            out[name.strip()] = tokens(value) if eq else ("1",)
        return out
    print(f"cmake_diff: no {config} definitions in {path}")
    sys.exit(2)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("rendered")
    p.add_argument("template")
    p.add_argument("vcxproj", nargs="+")
    p.add_argument("--config", default="Release")
    p.add_argument("--cc", default=os.environ.get("CC", "cl"),
                   help="the compiler whose preprocessor reads the header: cl.exe (or clang-cl) "
                        "is run as CC /nologo /E, any other as CC -E -x c")
    a = p.parse_args()

    names = template_names(a.template)
    if not names:
        print(f"cmake_diff: {a.template}: no #undef slots")
        return 2
    stale = sorted(set(KNOWN) - names)
    if stale:
        print(f"cmake_diff: allowed names the template has no slot for: {' '.join(stale)}")
        return 2

    got = rendered(a.cc, names, a.rendered)
    if not got:
        print(f"cmake_diff: {a.rendered} defines none of the template's names")
        return 2

    problems = []
    union, source = {}, {}
    for path in a.vcxproj:
        project = os.path.splitext(os.path.basename(path))[0]
        for n, v in cmake(path, a.config).items():
            if n not in names:
                continue
            if n in union and union[n] != v:
                problems.append(f"{n}: CMake gives {show_tokens(union[n])!r} in {source[n]} "
                                f"but {show_tokens(v)!r} in {project}")
                continue
            union.setdefault(n, v)
            source.setdefault(n, project)
    want = {n: v for n, v in union.items() if n not in UNUSED}

    allowed = []
    for name in sorted(set(got) | set(want)):
        g, w = got.get(name), want.get(name)
        if g == w:
            continue
        if w is None and name in KNOWN and g == tokens(KNOWN[name]):
            allowed.append(name)
            continue
        show = lambda v: "undefined" if v is None else repr(show_tokens(v)) if v else "defined (empty)"
        why = ""
        if name in UNUSED:
            why = " (read by no source: must stay undefined)"
        elif name in KNOWN and w is None:
            why = f" (allowed only as {KNOWN[name]!r}: {WHY[name]})"
        where = f" [{source[name]}]" if name in source else ""
        problems.append(f"{name}: rendering {show(g)}, CMake {show(w)}{where}{why}")

    print(f"cmake_diff: {len(set(got) | set(want))} of the template's {len(names)} names set by "
          f"either; CMake's from {len(a.vcxproj)} project(s): "
          f"{' '.join(os.path.splitext(os.path.basename(x))[0] for x in a.vcxproj)}")
    for kind, group in (("configure-only", CONFIGURE_ONLY), ("MSVC-skipped extension", MSVC_SKIPPED_EXTENSIONS)):
        hit = [n for n in allowed if n in group]
        print(f"cmake_diff: {len(hit)} allowed {kind} name(s): {' '.join(hit) or '-'}")
    for line in problems:
        print(f"DIFF {line}")
    print(f"cmake_diff: FAIL, {len(problems)} difference(s)" if problems else "cmake_diff: OK")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
