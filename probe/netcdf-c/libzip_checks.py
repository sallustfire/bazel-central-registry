"""libzip_checks.py: libzip 1.12.1's configure checks against upstream's own CMake checks.

  libzip_checks.py gen CMAKELISTS OUTDIR
    Writes OUTDIR/CMakeLists.txt, a project that runs upstream's function and symbol checks as
    upstream's CMakeLists.txt (CMAKELISTS, the copy the registry serves) writes them: its text from
    the "Request ISO C secure library functions" comment, which sets CMAKE_REQUIRED_DEFINITIONS,
    through check_function_exists(strtoull ...), unchanged. CMake writes each variable those lines
    set to results.txt in its build folder, one NAME=VALUE a line.

  libzip_checks.py compare RESULTS HEADER [--must NAME ...]
    Compares each variable in RESULTS with the rendered config.h HEADER: set (a CMake true value)
    must be "#define NAME", unset must be "#undef NAME". A name the header doesn't carry (its
    template has no line for it) is listed and not compared. Prints one line per disagreement and a
    count. Exit 1 when a name given with --must disagrees or is missing from RESULTS, else 0: the
    other disagreements are printed, not judged, so one that predates the change shows without
    failing it.

  libzip_checks.py plant HEADER NAME OUT
    Writes HEADER to OUT with NAME's answer flipped, for a planted fault.
"""

import re
import sys

START = "# Request ISO C secure library functions"
END = "check_function_exists(strtoull HAVE_STRTOULL)"
CHECK = re.compile(r"^check_(?:function|symbol)_exists\(\S+(?: \S+)? (HAVE_\w+)\)$", re.M)


def gen(cmakelists, outdir):
    src = open(cmakelists, encoding="utf-8").read().replace("\r\n", "\n")
    if src.count(START) != 1 or src.count(END) != 1:
        sys.exit("libzip_checks.py: %s has not exactly one '%s' and one '%s'" % (cmakelists, START, END))
    block = src[src.index(START):src.index(END) + len(END)]
    names = CHECK.findall(block)
    if not names:
        sys.exit("libzip_checks.py: no checks between the markers")
    lines = [
        "cmake_minimum_required(VERSION 3.14)",
        "project(libzip_checks LANGUAGES C)",
        "include(CheckFunctionExists)",
        "include(CheckSymbolExists)",
        "",
        block,
        "",
        'file(WRITE "${CMAKE_BINARY_DIR}/results.txt" "")',
    ]
    lines += ['file(APPEND "${CMAKE_BINARY_DIR}/results.txt" "%s=${%s}\\n")' % (n, n) for n in names]
    with open(outdir + "/CMakeLists.txt", "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("libzip_checks.py: %d checks from %s" % (len(names), cmakelists))


def cmake_true(value):
    v = value.strip().upper()
    return not (v in ("", "0", "OFF", "NO", "FALSE", "N", "IGNORE", "NOTFOUND") or v.endswith("-NOTFOUND"))


def header_answer(text, name):
    if re.search(r"^#define %s(?:\s|$)" % re.escape(name), text, re.M):
        return True
    if re.search(r"#undef %s\b" % re.escape(name), text):
        return False
    return None


def compare(results, header, must):
    res = {}
    for line in open(results, encoding="utf-8"):
        line = line.strip()
        if "=" in line:
            k, v = line.split("=", 1)
            res[k] = v
    text = open(header, encoding="utf-8").read().replace("\r", "")
    agree, absent, differ = 0, [], []
    for name, value in res.items():
        got = header_answer(text, name)
        if got is None:
            absent.append(name)
        elif got == cmake_true(value):
            agree += 1
        else:
            differ.append(name)
            print("differs: %s: upstream's CMake %s, the header %s" % (
                name, "set" if cmake_true(value) else "unset", "set" if got else "unset"))
    print("compared %d: %d agree, %d differ%s" % (
        agree + len(differ), agree, len(differ),
        "; not in the template: " + " ".join(absent) if absent else ""))
    bad = [n for n in must if n in differ or n not in res or n in absent]
    if bad:
        print("::error::libzip_checks.py: %s: disagrees with upstream's CMake on %s" % (header, " ".join(bad)))
        return 1
    return 0


def plant(header, name, out):
    text = open(header, encoding="utf-8").read().replace("\r", "")
    got = header_answer(text, name)
    if got is None:
        sys.exit("libzip_checks.py: %s has no line for %s" % (header, name))
    if got:
        text = re.sub(r"^#define %s(?:\s.*)?$" % re.escape(name), "/* #undef %s */" % name, text, count=1, flags=re.M)
    else:
        text = re.sub(r"^.*#undef %s\b.*$" % re.escape(name), "#define %s 1" % name, text, count=1, flags=re.M)
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def main(argv):
    if len(argv) == 4 and argv[1] == "gen":
        gen(argv[2], argv[3])
        return 0
    if len(argv) >= 4 and argv[1] == "compare":
        rest = argv[4:]
        must = []
        while rest:
            if rest[0] != "--must" or len(rest) < 2:
                sys.exit(__doc__)
            must.append(rest[1])
            rest = rest[2:]
        return compare(argv[2], argv[3], must)
    if len(argv) == 5 and argv[1] == "plant":
        plant(argv[2], argv[3], argv[4])
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
