#!/usr/bin/env python3
"""Show that cmake_diff.py guards: plant one fault at a time in the rendered header, and require
each to fail the check on exactly the name planted.

    python3 -I cmake_diff_plants.py <rendered expat_config.h> <expat_config.h.in> <expat_config.h.cmake>
                                    <CMake's expat_config.h> [<expat.vcxproj>] [--cc CL]

The arguments are cmake_diff.py's. The unchanged header is checked first, and its differences, if
any, are the baseline: each plant must give exit 1 with the baseline's differences and its own
name's, no more and no fewer. So the plants show the check working on this runner's compiler and
this runner's CMake header whether the real comparison passes or not. An empty rendered header, an
empty CMake header and an empty template must each be refused with exit 2, never passed. A plant
whose text is not in the header exactly once is an error, never skipped.

The plants' texts are those of a Windows rendering (no entropy source but rand_s), which is where
the probe runs this. Exit 0 when every plant is caught, 1 when one isn't.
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
    ("wrong value, the byte order", "BYTEORDER",
     "#define BYTEORDER 1234", "#define BYTEORDER 4321"),
    ("wrong value, a number the library reads", "XML_CONTEXT_BYTES",
     "#define XML_CONTEXT_BYTES 1024", "#define XML_CONTEXT_BYTES 0"),
    ("wrong value, a quoted string", "PACKAGE_STRING",
     '#define PACKAGE_STRING "expat 2.11.0"', '#define PACKAGE_STRING "expat 2.11.1"'),
    ("missing, a name both set", "XML_GE",
     "#define XML_GE 1", "/* #undef XML_GE */"),
    ("extra, an entropy source Windows lacks", "HAVE_GETRANDOM",
     "/* #undef HAVE_GETRANDOM */", "#define HAVE_GETRANDOM 1"),
    ("extra, the /dev/urandom reader CMake keeps off Windows", "XML_DEV_URANDOM",
     "/* #undef XML_DEV_URANDOM */", "#define XML_DEV_URANDOM 1"),
    ("extra, a name read by no source (UNUSED)", "HAVE_STDIO_H",
     "/* #undef HAVE_STDIO_H */", "#define HAVE_STDIO_H 1"),
    ("extra, big-endian in the branch the compiler takes", "WORDS_BIGENDIAN",
     "/* #  undef WORDS_BIGENDIAN */", "#  define WORDS_BIGENDIAN 1"),
    ("allowed name with another value", "XML_DTD",
     "#define XML_DTD 1", "#define XML_DTD 0"),
    ("allowed configure-only name with another value", "VERSION",
     '#define VERSION "2.11.0"', '#define VERSION "2.11.1"'),
]


def run(args):
    r = subprocess.run([sys.executable, "-I", CHECK] + args, capture_output=True, text=True)
    names = set(re.findall(r"^DIFF (\w+):", r.stdout, re.M))
    return r.returncode, names, r.stdout + r.stderr


def main():
    if len(sys.argv) < 5:
        print(__doc__)
        return 2
    header, t_in, t_cmake, cmake_header = sys.argv[1:5]
    rest = sys.argv[5:]
    text = open(header).read()
    rc, baseline, out = run([header, t_in, t_cmake, cmake_header] + rest)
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
            planted = os.path.join(tmp, "expat_config.h")
            with open(planted, "w") as f:
                f.write(text.replace(find, replace))
            rc, names, out = run([planted, t_in, t_cmake, cmake_header] + rest)
            want = baseline | {name}
            if rc == 1 and names == want and name not in baseline:
                print(f"CAUGHT {label}: {name}")
            else:
                print(f"MISSED {label}: {name}: exit {rc}, differences {' '.join(sorted(names)) or '-'}")
                print(out)
                failed += 1
        empty = os.path.join(tmp, "empty.h")
        open(empty, "w").close()
        for label, args in (("empty rendered header", [empty, t_in, t_cmake, cmake_header]),
                            ("empty CMake header", [header, t_in, t_cmake, empty]),
                            ("empty configure template", [header, empty, t_cmake, cmake_header])):
            rc, names, out = run(args + rest)
            if rc == 2:
                print(f"REFUSED {label}: exit 2")
            else:
                print(f"MISSED {label}: exit {rc}")
                print(out)
                failed += 1
    print(f"plants: FAIL, {failed} not caught" if failed else
          f"plants: OK, all {len(PLANTS)} faults caught and the 3 empty inputs refused")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
