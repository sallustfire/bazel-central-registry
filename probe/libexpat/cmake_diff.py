#!/usr/bin/env python3
"""Compare the module's rendered expat_config.h with the one upstream's CMake generates, as the
compiler reads both.

    python3 -I cmake_diff.py <rendered expat_config.h> <expat_config.h.in> <expat_config.h.cmake>
                             <CMake's expat_config.h> [<expat.vcxproj>] [--config Release] [--cc CL]

The module renders configure's template (expat_config.h.in). Upstream's CMake build writes its
own header from expat_config.h.cmake, so the names compared are the slots of both templates.
Under MSVC CMake also passes definitions on the command line, which the Visual Studio generator
records per configuration in the project file; given expat.vcxproj, any of those that names a slot
joins CMake's side (none did when this was written: _CRT_SECURE_NO_WARNINGS, XML_STATIC and the like
are no slot).

Both headers are read as the compiler reads them: upstream's templates keep names inside #if and
#ifndef blocks (WORDS_BIGENDIAN under AC_APPLE_UNIVERSAL_BUILD, XML_DEV_URANDOM outside _WIN32,
__func__ under _MSC_VER), so a scan of #define lines is not what the compiler sees. cl.exe has no
-dM, so each name is tested with #ifdef in a file that includes the header, and expanded, by the
compiler's own preprocessor (CL /nologo /E, or CC -E for a GNU-style driver); a name the compiler
predefines counts only where the header changes it. Values are compared token by token; a bare
"#define NAME" is defined and empty, as the compiler reads it.

Allowed differences, each named, and nothing else:
- UNUSED (config_diff.UNUSED and HAVE_MEMORY_H, which only CMake's template has): the header and
  system probes no source of the 2.11.0 tarball reads; must be undefined in the rendering,
  whatever CMake says;
- ALLOWED: one exact pair of values per name, rendering against CMake, each with its reason.
Anything else, including an allowed name at another value, is a difference.

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 when an input is empty
or unusable (no slots, a header that defines no slot, a preprocessor that fails or answers for
fewer names than asked, a project file with no definitions for the configuration).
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
UNUSED = _config_diff.UNUSED | {"HAVE_MEMORY_H"}

# name: (rendering, CMake, why). None is undefined, () defined and empty, ANY defined with any value.
ANY = ("<any value>",)
ALLOWED = {
    "XML_DTD": (("1",), (), "configure writes 1, CMake's #cmakedefine writes it empty; every source "
                "reads it with #ifdef or defined()"),
    "XML_NS": (("1",), (), "configure writes 1, CMake's #cmakedefine writes it empty; every source "
               "reads it with #ifdef or defined()"),
    # The entropy sources' names: defined on Linux and macOS, on neither side on Windows.
    **{n: (("1",), (), "configure writes 1, CMake's #cmakedefine writes it empty; every source "
           "reads it with defined()")
       for n in ("HAVE_ARC4RANDOM", "HAVE_ARC4RANDOM_BUF", "HAVE_GETENTROPY", "HAVE_GETRANDOM",
                 "HAVE_SYSCALL_GETRANDOM")},
    "VERSION": (('"2.11.0"',), None, "configure's AM_INIT_AUTOMAKE name, which CMake's template "
                "lacks; read by no source"),
    # Its value is __FUNCTION__, which cl.exe's preprocessor may itself expand, so only that CMake
    # defines it counts.
    "__func__": (None, ANY, "CMake's template alone maps it to __FUNCTION__ under _MSC_VER; only "
                 "the tests read __func__, which cl.exe has known since Visual Studio 2015"),
}

MARK, END = "expat_cmake_diff_probe", "expat_cmake_diff_end"
GUARD = "EXPAT_CONFIG_H"


def tokens(value):
    """A C token sequence, so that spacing the preprocessor adds or drops doesn't count."""
    return tuple(re.findall(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\w+|\S', value))


def show(v):
    return "undefined" if v is None else repr(" ".join(v)) if v else "defined (empty)"


def in_slots(path):
    return set(re.findall(r"^\s*#\s*undef\s+(\w+)", open(path).read(), re.M))


def cmake_slots(path):
    text = open(path).read()
    names = set(re.findall(r"^\s*#\s*(?:cmakedefine01|cmakedefine|define)\s+(\w+)", text, re.M))
    return names - {GUARD}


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


def header_macros(cc, names, path):
    base = probe(cc, names, None)
    full = probe(cc, names, path)
    return {n: v for n, v in full.items() if base.get(n) != v}


def project_definitions(path, config):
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
            # cl.exe reads /DNAME as NAME=1, and /DNAME= as defined empty.
            out[name.strip()] = tokens(value) if eq else ("1",)
        return out
    print(f"cmake_diff: no {config} definitions in {path}")
    sys.exit(2)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("rendered")
    p.add_argument("template_in")
    p.add_argument("template_cmake")
    p.add_argument("cmake_header")
    p.add_argument("vcxproj", nargs="?")
    p.add_argument("--config", default="Release")
    p.add_argument("--cc", default=os.environ.get("CC", "cl"),
                   help="the compiler whose preprocessor reads the headers: cl.exe (or clang-cl) "
                        "is run as CC /nologo /E, any other as CC -E -x c")
    a = p.parse_args()

    slots_in, slots_cmake = in_slots(a.template_in), cmake_slots(a.template_cmake)
    if not slots_in or not slots_cmake:
        print(f"cmake_diff: a template has no slots ({len(slots_in)} in {a.template_in}, "
              f"{len(slots_cmake)} in {a.template_cmake})")
        return 2
    names = slots_in | slots_cmake
    stale = sorted(set(ALLOWED) - names)
    if stale:
        print(f"cmake_diff: allowed names neither template has a slot for: {' '.join(stale)}")
        return 2

    got = header_macros(a.cc, names, a.rendered)
    if not got:
        print(f"cmake_diff: {a.rendered} defines none of the slots")
        return 2
    want = header_macros(a.cc, names, a.cmake_header)
    if not want:
        print(f"cmake_diff: {a.cmake_header} defines none of the slots")
        return 2

    problems = []
    from_project = 0
    if a.vcxproj:
        for n, v in project_definitions(a.vcxproj, a.config).items():
            if n not in names:
                continue
            from_project += 1
            if n in want and want[n] != v:
                problems.append(f"{n}: CMake's header gives {show(want[n])}, its project {show(v)}")
            want[n] = v

    allowed = []
    for name in sorted(set(got) | set(want)):
        g, w = got.get(name), want.get(name)
        if name in UNUSED:
            if g is not None:
                problems.append(f"{name}: rendering {show(g)}, CMake {show(w)} "
                                f"(read by no source: must stay undefined)")
            elif w is not None:
                allowed.append(name)
            continue
        if g == w:
            continue
        if name in ALLOWED and g == ALLOWED[name][0] and (
                w == ALLOWED[name][1] or (ALLOWED[name][1] == ANY and w is not None)):
            allowed.append(name)
            continue
        why = ""
        if name in ALLOWED:
            r, c, reason = ALLOWED[name]
            why = f" (allowed only as rendering {show(r)} against CMake {show(c)}: {reason})"
        problems.append(f"{name}: rendering {show(g)}, CMake {show(w)}{why}")

    print(f"cmake_diff: {len(names)} slots ({len(slots_in)} configure, {len(slots_cmake)} CMake); "
          f"{len(set(got) | set(want))} set by either; {from_project} from the project's definitions")
    hit = [n for n in allowed if n in UNUSED]
    print(f"cmake_diff: {len(hit)} defined by CMake alone and read by no source: {' '.join(hit) or '-'}")
    hit = [n for n in allowed if n in ALLOWED]
    print(f"cmake_diff: {len(hit)} allowed by name and value: {' '.join(hit) or '-'}")
    for line in problems:
        print(f"DIFF {line}")
    print(f"cmake_diff: FAIL, {len(problems)} difference(s)" if problems else "cmake_diff: OK")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
