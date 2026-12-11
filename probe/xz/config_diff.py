#!/usr/bin/env python3
"""Compare a rendered xz config.h with a stock ./configure run's config.h, macro by macro.

    python3 -I config_diff.py <rendered config.h> <reference config.h> [--cc CC] [--cc-arg ARG ...]

--cc-arg passes one more argument to CC ahead of the others, as many times as given: a cross
compiler's target, such as --cc-arg=--target=x86_64-w64-windows-gnu, so that both headers are read
with the target's predefinitions.

Each header is run through the C preprocessor (CC -E -dM), so the #if blocks in upstream's
template (AC_APPLE_UNIVERSAL_BUILD's WORDS_BIGENDIAN, the #ifndef guards around the system
extension macros) count as the compiler evaluates them. A macro counts when the header defines it
or gives it another value than the compiler's own predefinition. Values are compared with runs of
whitespace folded.

Allowed differences, and nothing else: the names in UNUSED must be undefined in the rendering,
whatever the reference says. No source file of the 5.8.5 tarball reads them (src/, lib/, tests/;
measured with census.py), and the overlay renders only what a source reads.

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 on a usage error.
"""
import argparse
import os
import subprocess
import sys
import tempfile

UNUSED = frozenset(
    # AC_INCLUDES_DEFAULT's header probes, read by no source
    """HAVE_STDIO_H HAVE_STDLIB_H HAVE_STRING_H HAVE_SYS_STAT_H HAVE_SYS_TYPES_H HAVE_UNISTD_H
    HAVE_WCHAR_H STDC_HEADERS"""
    # gettext's: only ENABLE_NLS is read
    """ HAVE_GETTEXT HAVE_DCGETTEXT HAVE_ICONV HAVE_CFLOCALECOPYPREFERREDLANGUAGES
    HAVE_CFPREFERENCESCOPYAPPVALUE"""
    # gl_GETOPT's: only HAVE_OPTRESET and __GETOPT_PREFIX are read
    """ HAVE_GETOPT_H HAVE_GETOPT_LONG"""
    # Libtool's and AX_PTHREAD's
    """ HAVE_DLFCN_H LT_OBJDIR HAVE_PTHREAD_PRIO_INHERIT PTHREAD_CREATE_JOINABLE"""
    # AC_TYPE_UINTPTR_T's; uintptr_t itself is read
    """ HAVE_UINTPTR_T"""
    # AC_USE_SYSTEM_EXTENSIONS's Minix probe; and AC_C_BIGENDIAN's universal-binary switch
    """ HAVE_MINIX_CONFIG_H AC_APPLE_UNIVERSAL_BUILD""".split()
)


def macros(cc, path, cc_args=()):
    """{name: value} the header defines, as the compiler's preprocessor evaluates it."""
    with tempfile.TemporaryDirectory() as tmp:
        empty = os.path.join(tmp, "empty.h")
        open(empty, "w").close()

        def dump(p):
            out = subprocess.run([cc, *cc_args, "-E", "-dM", "-x", "c", p], check=True, capture_output=True, text=True).stdout
            result = {}
            for line in out.splitlines():
                parts = line.split(None, 2)
                if len(parts) >= 2 and parts[0] == "#define":
                    name = parts[1]
                    result[name] = " ".join(parts[2].split()) if len(parts) == 3 else ""
            return result

        base = dump(empty)
        full = dump(path)
    return {n: v for n, v in full.items() if base.get(n) != v}


def show(v):
    return "undefined" if v is None else f"defined as {v!r}" if v else "defined (empty)"


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("rendered")
    p.add_argument("reference")
    p.add_argument("--cc", default=os.environ.get("CC", "cc"))
    p.add_argument("--cc-arg", action="append", default=[], dest="cc_args")
    a = p.parse_args(argv)

    rendered = macros(a.cc, a.rendered, a.cc_args)
    reference = macros(a.cc, a.reference, a.cc_args)
    if not reference:
        print(f"config_diff: {a.reference}: no macros found")
        return 2

    expected = {n: v for n, v in reference.items() if n not in UNUSED}
    problems = []
    for name in sorted(set(reference) | set(rendered)):
        want = expected.get(name)
        got = rendered.get(name)
        if got != want:
            why = " (read by no source: must stay undefined)" if name in UNUSED else ""
            problems.append(f"{name}: rendering {show(got)}, expected {show(want)}{why}")

    allowed = sorted(n for n in UNUSED if n in reference)
    print(f"config_diff: {len(set(reference) | set(rendered))} macros compared; "
          f"{len(allowed)} defined in the reference but read by no source: {' '.join(allowed)}")
    for line in problems:
        print(f"DIFF {line}")
    if problems:
        print(f"config_diff: FAIL, {len(problems)} difference(s)")
        return 1
    print("config_diff: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
