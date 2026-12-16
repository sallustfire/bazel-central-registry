"""zlib_on_reference.py CMAKE_HEADER OUT: the H5pubconf.h that upstream's CMake configure writes with
HDF5_ENABLE_ZLIB_SUPPORT=ON, made from the one it wrote with its default (OFF) on this runner.

The module's default is zlib on (--@hdf5//:zlib), upstream's CMake default is off, and a CMake
configure with zlib on needs a zlib that CMake's find_package finds, which the Windows runners
lack. But the on configure differs from the off one in three lines only: config/HDF5UseZLIB.cmake
runs no check of its own, and once find_package(ZLIB) succeeds it sets H5_HAVE_FILTER_DEFLATE,
H5_HAVE_ZLIB_H and H5_HAVE_LIBZ to 1 (and stops the configure with FATAL_ERROR when it fails).
Measured on Linux with CMake 3.28.3 on 2026-12-15: off and on differ in exactly those three
lines. So OUT is CMAKE_HEADER with each of the three "/* #undef NAME */" lines turned into
"#define NAME 1", and nothing else changed.

Exit 0 when OUT is written, 2 when CMAKE_HEADER is missing or doesn't hold each of the three as
one "/* #undef NAME */" line (a CMake output that already had them set, or no H5pubconf.h at all,
would make the comparison mean nothing, so it is an error, never a pass).
"""
import re
import sys

ZLIB_MACROS = ("H5_HAVE_FILTER_DEFLATE", "H5_HAVE_LIBZ", "H5_HAVE_ZLIB_H")


def main(argv):
    if len(argv) != 2:
        print("usage: zlib_on_reference.py CMAKE_HEADER OUT")
        return 2
    try:
        with open(argv[0], "rb") as f:
            text = f.read().decode("utf-8", errors="replace")
    except OSError as e:
        print("zlib_on_reference: ERROR, %s" % e)
        return 2
    lines = text.replace("\r\n", "\n").split("\n")
    for name in ZLIB_MACROS:
        undef = re.compile(r"^/\*\s*#undef\s+%s\s*\*/\s*$" % name)
        hits = [i for i, line in enumerate(lines) if undef.match(line)]
        other = [i for i, line in enumerate(lines) if re.search(r"\b%s\b" % name, line) and i not in hits]
        if len(hits) != 1 or other:
            print("zlib_on_reference: ERROR, %s: %d unset line(s) and %d other line(s) naming it in %s" % (
                name, len(hits), len(other), argv[0]))
            return 2
        lines[hits[0]] = "#define %s 1" % name
        print("zlib_on_reference: line %d, %s: set to 1" % (hits[0] + 1, name))
    with open(argv[1], "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines))
    print("zlib_on_reference: OK, %s written with %s set" % (argv[1], ", ".join(ZLIB_MACROS)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
