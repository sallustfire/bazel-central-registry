#!/usr/bin/env python3
"""Compare a rendered config.h with one of upstream configure's reference headers.

    python3 config_diff.py <rendered config.h> <reference config.h> [--arm NAME ...]

Every macro that either file mentions (as "#define NAME ..." or "/* #undef NAME */")
is compared: defined or not, and the value, with runs of whitespace folded.

Allowed differences, and nothing else:
  * The 23 names of plan D4 must stay undefined in the rendering, whatever the
    reference says (9 read only by ref_cache/, 14 read by no source).
  * Each --arm changes what the reference is taken to say, for a rendering made
    with flags the reference was not made with (see ARMS below).

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 on a
usage or parse error.
"""
import argparse
import re
import sys

# Plan D4, measured over the 1.25 tarball's sources.
EXPECTED_UNDEFINED = frozenset(
    # read only by ref_cache/ sources
    """HAVE_DECL_AI_ADDRCONFIG HAVE_DECL_AI_V4MAPPED HAVE_DECL_EHOSTDOWN HAVE_DECL_ENONET
    HAVE_EPOLL HAVE_FREEBSD_SENDFILE HAVE_LINUX_SENDFILE HAVE_MACOS_SENDFILE PW_HAVE_EDGE"""
    # read by no source
    """ HAVE_GETPAGESIZE HAVE_INTTYPES_H HAVE_LIBZ HAVE_STDINT_H HAVE_STDIO_H HAVE_STDLIB_H
    HAVE_STRINGS_H HAVE_STRING_H HAVE_SYS_PARAM_H HAVE_SYS_STAT_H HAVE_SYS_TYPES_H
    HAVE_UNISTD_H STDC_HEADERS UBSAN""".split()
)
assert len(EXPECTED_UNDEFINED) == 23

# An arm maps macro -> value the rendering must have (None = undefined).
# "-off" arms compare a rendering with that flag false against a reference made
# with it on; "-on" arms the reverse (S7: MinGW defaults against the MinGW
# all-off reference). The 15-macro difference between the two Linux references
# is the four -off arms plus seven ref-cache macros already in EXPECTED_UNDEFINED.
ARMS = {
    "bz2-off": {"HAVE_LIBBZ2": None},
    "lzma-off": {"HAVE_LIBLZMA": None, "HAVE_LZMA_H": None},
    "libdeflate-off": {"HAVE_LIBDEFLATE": None},
    "libcurl-off": {"HAVE_LIBCURL": None, "ENABLE_GCS": None, "ENABLE_S3": None, "HAVE_HMAC": None},
    "mbedtls": {"HAVE_HMAC": None, "ENABLE_S3": None},
    "bz2-on": {"HAVE_LIBBZ2": "1"},
    "lzma-on": {"HAVE_LIBLZMA": "1", "HAVE_LZMA_H": "1"},
    "libdeflate-on": {"HAVE_LIBDEFLATE": "1"},
}

DEFINE = re.compile(r"^\s*#\s*define\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s+(.*?))?\s*$")
UNDEF = re.compile(r"^\s*/\*\s*#\s*undef\s+([A-Za-z_][A-Za-z0-9_]*)\s*\*/\s*$")
BARE_UNDEF = re.compile(r"^\s*#\s*undef\s+([A-Za-z_][A-Za-z0-9_]*)\s*$")


def parse(path):
    """Return {macro: value or None}. A macro named twice is an error."""
    out = {}
    with open(path, encoding="utf-8") as f:
        text = f.read()
    # Drop block comments that are not "/* #undef X */" placeholders, so prose
    # inside comments can't be read as a directive.
    lines = []
    in_comment = False
    for raw in text.splitlines():
        line = raw
        if in_comment:
            end = line.find("*/")
            if end < 0:
                continue
            line = line[end + 2:]
            in_comment = False
        if UNDEF.match(line):
            lines.append(line)
            continue
        while True:
            start = line.find("/*")
            if start < 0:
                break
            end = line.find("*/", start + 2)
            if end < 0:
                line = line[:start]
                in_comment = True
                break
            line = line[:start] + " " + line[end + 2:]
        lines.append(line)
    for n, line in enumerate(lines, 1):
        m = DEFINE.match(line)
        if m:
            name, value = m.group(1), " ".join((m.group(2) or "").split())
        else:
            m = UNDEF.match(line) or BARE_UNDEF.match(line)
            if not m:
                if line.strip().startswith("#") and not re.match(r"^\s*#\s*(if|ifdef|ifndef|else|elif|endif)\b", line):
                    raise SystemExit(f"config_diff: {path}: unrecognized directive: {line.strip()}")
                continue
            name, value = m.group(1), None
        if name in out:
            raise SystemExit(f"config_diff: {path}: {name} appears twice")
        out[name] = value
    return out


def show(v):
    return "undefined" if v is None else f"defined as {v!r}" if v else "defined (empty)"


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("rendered")
    p.add_argument("reference")
    p.add_argument("--arm", action="append", default=[], choices=sorted(ARMS))
    a = p.parse_args(argv)

    rendered = parse(a.rendered)
    reference = parse(a.reference)
    if not reference:
        raise SystemExit(f"config_diff: {a.reference}: no macros found")

    expected = dict(reference)
    for arm in a.arm:
        for name, value in ARMS[arm].items():
            if name not in expected:
                raise SystemExit(f"config_diff: arm {arm} names {name}, which the reference lacks")
            expected[name] = value
    for name in EXPECTED_UNDEFINED:
        if name in expected:
            expected[name] = None

    problems = []
    for name in sorted(set(expected) | set(rendered)):
        if name not in expected:
            problems.append(f"{name}: in the rendering ({show(rendered[name])}) but not in the reference")
        elif name not in rendered:
            problems.append(f"{name}: missing from the rendering (reference: {show(expected[name])})")
        elif rendered[name] != expected[name]:
            why = " (D4: must stay undefined)" if name in EXPECTED_UNDEFINED else ""
            problems.append(f"{name}: rendering {show(rendered[name])}, expected {show(expected[name])}{why}")

    allowed = sorted(n for n in EXPECTED_UNDEFINED if n in reference and reference[n] is not None)
    print(f"config_diff: {len(expected)} macros compared; arms: {', '.join(a.arm) or 'none'}; "
          f"{len(allowed)} defined in the reference but expected undefined (D4)")
    for line in problems:
        print(f"DIFF {line}")
    if problems:
        print(f"config_diff: FAIL, {len(problems)} difference(s)")
        return 1
    print("config_diff: OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
