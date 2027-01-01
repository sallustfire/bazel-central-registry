"""answers.py: two answers of the configuration that H5pubconf.h does not show, compared with the ones
upstream's own CMake configure gave on the same runner.

  answers.py cancellation BUILD_NINJA HEADER BAZEL_NM CMAKE_NM
  answers.py link CONFIGURE_TXT CMAKE_CACHE FLAGS_FILE

cancellation: upstream checks for pthread_cancel and pthread_setcancelstate and hands the result to the
compiler as -DH5_HAVE_PTHREAD_CANCELLATION=1. The module hands it over in a generated header, HEADER,
that the C library's compiles include with -include. A library compiled without it builds and passes
its tests all the same, so nothing else here would show its loss. HEADER must define the macro exactly
when BUILD_NINJA's compiles do, and the same object files of the two static libraries (BAZEL_NM and
CMAKE_NM, `nm` of each) must refer to pthread_setcancelstate: at least one when it is defined, none
when it is not.

link: the libraries upstream links the C library to, "LINK_LIBS=..." in CONFIGURE_TXT, in their order,
against the flags in FLAGS_FILE, which the module's library puts on every link as @FILE. NAME stands
for -lNAME, and Threads::Threads for what FindThreads settled on, read from CMAKE_CACHE.

Prints what each side has, then one line that starts "cancellation: " or "link: ". Exit 0 when they
agree, 1 when they don't, 2 when an input can't be read or doesn't hold what it should.
"""
import re
import sys

MACRO = "H5_HAVE_PTHREAD_CANCELLATION"
# GNU nm heads a member's symbols with "H5E.o:", Apple's with "libhdf5.a(H5E.o):".
MEMBER = re.compile(r"^(?:.*\()?([^()\s]+\.o)\)?:$")


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().replace("\r", "")


def members(path):
    """The archive's members, and those that refer to pthread_setcancelstate, by source name."""
    every, users, at = set(), set(), None
    for line in read(path).split("\n"):
        m = MEMBER.match(line.strip())
        if m:
            at = re.sub(r"(\.pic|\.c)*\.o$", "", m.group(1).rsplit("/", 1)[-1])
            every.add(at)
        elif at and re.search(r"\bU _?pthread_setcancelstate\b", line):
            users.add(at)
    if len(every) < 300:
        raise ValueError("%s lists %d object files, not a whole C library" % (path, len(every)))
    return users


def cancellation(ninja, header, bazel_nm, cmake_nm):
    text, head = read(ninja), read(header)
    compiles = len(re.findall(r"^  DEFINES = ", text, re.M))
    defined = len(re.findall(r"^  DEFINES = .*-D%s=1\b" % MACRO, text, re.M))
    if not compiles:
        raise ValueError("no compile with DEFINES in %s" % ninja)
    cmake = defined > 0
    state = [s for s, rx in (("set", r"^#define %s 1$"), ("unset", r"^/\* #undef %s \*/$"))
             if re.search(rx % MACRO, head, re.M)]
    if len(state) != 1:
        raise ValueError("%s neither sets nor unsets %s: %r" % (header, MACRO, head))
    bazel = state[0] == "set"
    users, cmake_users = members(bazel_nm), members(cmake_nm)
    print("upstream's CMake: %s %s, on %d of %d compile rules; used by %s" % (
        MACRO, "set" if cmake else "unset", defined, compiles, " ".join(sorted(cmake_users)) or "no object file"))
    print("the module: %s %s; used by %s" % (MACRO, state[0], " ".join(sorted(users)) or "no object file"))
    ok = bazel == cmake and users == cmake_users and bool(users) == cmake
    print("cancellation: %s, %s (upstream's CMake: %s), used by %s (upstream's: %s)" % (
        "OK" if ok else "FAIL", state[0], "set" if cmake else "unset", " ".join(sorted(users)) or "none",
        " ".join(sorted(cmake_users)) or "none"))
    return 0 if ok else 1


def link(configure, cache, flags_file):
    m = re.findall(r"^-- LINK_LIBS=(.*)$", read(configure), re.M)
    if len(m) != 1:
        raise ValueError("%d LINK_LIBS lines in %s" % (len(m), configure))
    text = read(cache)
    yes = {k for k, v in re.findall(r"^(\w+):INTERNAL=(.*)$", text, re.M) if v not in ("", "0", "FALSE")}
    threads = ([] if "CMAKE_HAVE_LIBC_PTHREAD" in yes else ["-pthread"] if "THREADS_HAVE_PTHREAD_ARG" in yes else
               ["-lpthreads"] if "CMAKE_HAVE_PTHREADS_CREATE" in yes else ["-lpthread"] if "CMAKE_HAVE_PTHREAD_CREATE" in yes else None)
    if threads is None:
        raise ValueError("no FindThreads answer in %s" % cache)
    want = []
    for lib in [x for x in m[0].split(";") if x]:
        want += threads if lib == "Threads::Threads" else [lib if lib.startswith("-") else "-l" + lib]
    got = read(flags_file).split()
    print("upstream's CMake: LINK_LIBS=%s: %s" % (m[0], " ".join(want) or "(none)"))
    print("the module: %s" % (" ".join(got) or "(none)"))
    ok = got == want
    print("link: %s, %s (upstream's CMake: %s)" % ("OK" if ok else "FAIL", " ".join(got) or "none", " ".join(want) or "none"))
    return 0 if ok else 1


def main(argv):
    what = {"cancellation": (cancellation, 4), "link": (link, 3)}.get(argv[0] if argv else "")
    if not what or len(argv) != what[1] + 1:
        print("usage: answers.py cancellation BUILD_NINJA HEADER BAZEL_NM CMAKE_NM | link CONFIGURE_TXT CMAKE_CACHE FLAGS_FILE")
        return 2
    try:
        return what[0](*argv[1:])
    except (OSError, ValueError) as e:
        print("%s: ERROR, %s" % (argv[0], e))
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
