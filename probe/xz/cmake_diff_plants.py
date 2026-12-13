#!/usr/bin/env python3
"""Show that cmake_diff.py guards: plant one fault at a time in the rendered header, and require
each to fail the check on exactly the name planted.

    python3 -I cmake_diff_plants.py <rendered config.h> <config.h.in> <project.vcxproj> [...] [--cc CL]

The arguments are cmake_diff.py's. The unchanged header is checked first, and its differences, if
any, are the baseline: each plant must give exit 1 with the baseline's differences and its own
name's, no more and no fewer. So the plants show the check working on this runner's compiler and
this runner's CMake projects whether the real comparison passes or not. An empty header and an
empty template must be refused with exit 2, never passed. A plant whose text no longer matches the
header is an error, never skipped.

Exit 0 when every plant is caught, 1 when one isn't.
"""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
CHECK = os.path.join(HERE, "cmake_diff.py")

# (label, the name it must be caught on, the text to find in the rendered header, its replacement)
PLANTS = [
    ("wrong value, a liblzma result", "HAVE_VISIBILITY",
     "#define HAVE_VISIBILITY 0", "#define HAVE_VISIBILITY 1"),
    ("wrong value, a quoted string", "PACKAGE_NAME",
     '#define PACKAGE_NAME "XZ Utils"', '#define PACKAGE_NAME "XZ Utilz"'),
    ("missing, a name liblzma's CMake sets", "HAVE_CHECK_CRC64",
     "#define HAVE_CHECK_CRC64 1", "/* #undef HAVE_CHECK_CRC64 */"),
    ("missing, a name only xz's CMake project sets", "ASSUME_RAM",
     "#define ASSUME_RAM 128", "/* #undef ASSUME_RAM */"),
    ("extra, a slot CMake leaves undefined under MSVC", "HAVE_FUTIMENS",
     "/* #undef HAVE_FUTIMENS */", "#define HAVE_FUTIMENS 1"),
    ("extra, a name read by no source (UNUSED)", "HAVE_STDIO_H",
     "/* #undef HAVE_STDIO_H */", "#define HAVE_STDIO_H 1"),
    ("extra, big-endian in the branch the compiler takes", "WORDS_BIGENDIAN",
     "/* #  undef WORDS_BIGENDIAN */", "#  define WORDS_BIGENDIAN 1"),
    ("allowed extension name with another value", "_GNU_SOURCE",
     "# define _GNU_SOURCE 1", "# define _GNU_SOURCE 2"),
    ("allowed configure-only name with another value", "SIZEOF_SIZE_T",
     "#define SIZEOF_SIZE_T 8", "#define SIZEOF_SIZE_T 4"),
]


def run(header, template, rest):
    r = subprocess.run([sys.executable, "-I", CHECK, header, template] + rest, capture_output=True, text=True)
    names = set(re.findall(r"^DIFF (\w+):", r.stdout, re.M))
    return r.returncode, names, r.stdout + r.stderr


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        return 2
    header, template, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    text = open(header).read()
    rc, baseline, out = run(header, template, rest)
    if rc not in (0, 1):
        print(out)
        print(f"plants: the unchanged header gave exit {rc}")
        return 1
    print(f"plants: unchanged header: exit {rc}, {len(baseline)} difference(s)"
          f"{': ' + ' '.join(sorted(baseline)) if baseline else ''}")
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        for label, name, find, replace in PLANTS:
            if text.count(find) != 1:
                print(f"MISSED {label}: {find!r} is in the header {text.count(find)} times, not once")
                failed += 1
                continue
            planted = os.path.join(tmp, "config.h")
            with open(planted, "w") as f:
                f.write(text.replace(find, replace))
            rc, names, out = run(planted, template, rest)
            want = baseline | {name}
            if rc == 1 and names == want and name not in baseline:
                print(f"CAUGHT {label}: {name}")
            else:
                print(f"MISSED {label}: {name}: exit {rc}, differences {' '.join(sorted(names)) or '-'}")
                print(out)
                failed += 1
        for label, h, t in (("empty header", True, False), ("empty template", False, True)):
            empty = os.path.join(tmp, "empty.h")
            open(empty, "w").close()
            rc, names, out = run(empty if h else header, empty if t else template, rest)
            if rc == 2:
                print(f"REFUSED {label}: exit 2")
            else:
                print(f"MISSED {label}: exit {rc}")
                print(out)
                failed += 1
    print(f"plants: FAIL, {failed} not caught" if failed else
          f"plants: OK, all {len(PLANTS)} faults caught and both empty inputs refused")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
