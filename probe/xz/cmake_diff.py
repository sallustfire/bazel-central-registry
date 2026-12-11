#!/usr/bin/env python3
"""Compare a rendered xz config.h with the definitions upstream's CMake gives liblzma under MSVC.

    python3 -I cmake_diff.py <rendered config.h> <config.h.in> <liblzma.vcxproj> [--config Release]

Upstream's MSVC build writes no config.h: CMake passes each result as a definition on the compiler
command line, which the Visual Studio generator records per configuration in the project file's
PreprocessorDefinitions. Only names that config.h.in leaves a slot for are compared, so the
definitions that CMake adds for other reasons (TUKLIB_SYMBOL_PREFIX, DLL_EXPORT, the Windows SDK's
own) stay out. The names in config_diff.UNUSED must be undefined in the rendering. A value counts
as CMake writes it, "1" where it gives none.

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 on a usage error.
"""
import argparse
import importlib.util
import os
import re
import sys
import xml.etree.ElementTree as ET

# Under python3 -I the script's own folder is not on sys.path, so config_diff.py, its neighbour,
# is loaded by its path.
_spec = importlib.util.spec_from_file_location(
    "config_diff", os.path.join(os.path.dirname(os.path.abspath(__file__)), "config_diff.py"))
_config_diff = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_config_diff)
UNUSED = _config_diff.UNUSED


def template_names(path):
    return set(re.findall(r"^\s*#\s*undef\s+(\w+)", open(path).read(), re.M))


def rendered(path):
    out = {}
    for line in open(path):
        m = re.match(r"^\s*#\s*define\s+(\w+)(?:\s+(.*?))?\s*$", line)
        if m:
            out[m.group(1)] = " ".join((m.group(2) or "1").split())
    return out


def cmake(path, config):
    root = ET.parse(path).getroot()
    ns = {"m": root.tag.split("}")[0].strip("{")}
    for group in root.findall("m:ItemDefinitionGroup", ns):
        if config not in (group.get("Condition") or ""):
            continue
        node = group.find("m:ClCompile/m:PreprocessorDefinitions", ns)
        if node is None:
            continue
        out = {}
        for item in node.text.split(";"):
            if not item or item.startswith("%("):
                continue
            name, _, value = item.partition("=")
            # Kept as the C token CMake passes, quotes included (PACKAGE_NAME="XZ Utils"), as
            # the rendered header writes it.
            out[name] = " ".join(value.split()) or "1"
        return out
    sys.exit(f"cmake_diff: no {config} definitions in {path}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("rendered")
    p.add_argument("template")
    p.add_argument("vcxproj")
    p.add_argument("--config", default="Release")
    a = p.parse_args()
    names = template_names(a.template)
    got = {n: v for n, v in rendered(a.rendered).items() if n in names}
    want = {n: v for n, v in cmake(a.vcxproj, a.config).items() if n in names and n not in UNUSED}
    problems = []
    for name in sorted(set(got) | set(want)):
        if got.get(name) != want.get(name):
            show = lambda v: "undefined" if v is None else f"{v!r}"
            problems.append(f"{name}: rendering {show(got.get(name))}, CMake {show(want.get(name))}")
    print(f"cmake_diff: {len(set(got) | set(want))} of the template's {len(names)} names set by either")
    for line in problems:
        print(f"DIFF {line}")
    print(f"cmake_diff: FAIL, {len(problems)} difference(s)" if problems else "cmake_diff: OK")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
