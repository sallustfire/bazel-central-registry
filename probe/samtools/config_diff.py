#!/usr/bin/env python3
"""Compare a rendered samtools config.h with one of upstream configure's reference headers.

    python3 config_diff.py <rendered config.h> <reference config.h> [--arm NAME ...]

This is htslib's config_diff.py (../htslib/config_diff.py in this probe),
loaded and reused as it stands, with samtools' own lists:

  * The 16 names of plan D4 that no samtools source or system header reads must
    stay undefined in the rendering, whatever the reference says.
  * The arms below change what the reference is taken to say, for a rendering
    made with flags (or a curses library) the reference was not made with.

Every other macro either file mentions is compared: defined or not, and the
value, with runs of whitespace folded. The one reference this probe carries,
beside this file, is the header upstream's configure wrote for MinGW-w64:

  config.h.mingw-x86_64-without-curses   ./configure --host=x86_64-w64-mingw32 --without-curses
                                         --disable-bz2 --disable-lzma --disable-libcurl
                                         --disable-libdeflate (no --arm)

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 on a
usage or parse error.
"""
import importlib.util
import os
import sys

HTSLIB_CONFIG_DIFF = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "htslib", "config_diff.py")
_spec = importlib.util.spec_from_file_location("htslib_config_diff", HTSLIB_CONFIG_DIFF)
c = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(c)

# Plan D4, measured over the 1.25 tarball's sources: in config.h.in and read by
# no source and no system header.
EXPECTED_UNDEFINED = frozenset(
    """HAVE_CURSES_COLOR HAVE_CURSES_ENHANCED HAVE_CURSES_OBSOLETE HAVE_NCURSES HAVE_NCURSESW
    HAVE_INTTYPES_H HAVE_LIBZ HAVE_STDINT_H HAVE_STDIO_H HAVE_STDLIB_H HAVE_STRINGS_H
    HAVE_STRING_H HAVE_SYS_STAT_H HAVE_SYS_TYPES_H HAVE_UNISTD_H STDC_HEADERS""".split()
)
assert len(EXPECTED_UNDEFINED) == 16

# An arm maps macro -> value the rendering must have (None = undefined).
ARMS = {
    # a curses=false rendering against the curses reference
    "curses-off": {"HAVE_CURSES": None, "HAVE_CURSES_H": None},
    # a curses=true rendering against a --without-curses reference
    "curses-on": {"HAVE_CURSES": "1", "HAVE_CURSES_H": "1"},
    # the curses arm against the stock run, which found the system's ncursesw
    # first: configure then defines the ncursesw header macro instead (D4)
    "ncursesw-stock": {"HAVE_CURSES_H": "1", "HAVE_NCURSESW_CURSES_H": None},
}

c.EXPECTED_UNDEFINED = EXPECTED_UNDEFINED
c.ARMS = ARMS
c.__doc__ = __doc__

if __name__ == "__main__":
    sys.exit(c.main())
