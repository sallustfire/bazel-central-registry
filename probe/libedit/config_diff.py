#!/usr/bin/env python3
"""Compare the module's configure checks with a run of upstream's ./configure on the same machine.

    python3 -I config_diff.py CONFIG_H LIBRARY STOCK

CONFIG_H is the module's generated header, and LIBRARY its static library, whose symbols show which
replacement functions it compiled. STOCK is upstream's source tree after ./configure.

Each header goes through the compiler's preprocessor, and only macros that one of upstream's sources
names are compared. Exit 0 when all agree, 1 when they don't.
"""
import os
import re
import subprocess
import sys

# No source reads these on macOS or Linux, where curses.h and termcap.h are found: sys.h reads
# HAVE_SYS_TYPES_H on Solaris only, and terminal.c the other two in place of those headers.
UNREAD = {"HAVE_NCURSES_H", "HAVE_SYS_TYPES_H", "HAVE_TERM_H"}

# src/Makefile.am compiles src/NAME.c, which defines NAME, unless its condition HAVE_<NAME> holds.
REPLACEMENTS = ["getline", "strlcat", "strlcpy", "unvis", "vis"]


def macros(header, src):
    out = subprocess.run(
        ["cc", "-E", "-dM", "-x", "c", "-I", src, header], check=True, capture_output=True, text=True
    ).stdout
    found = {}
    for line in out.splitlines():
        parts = line.split(None, 2)
        found[parts[1]] = " ".join(parts[2].split()) if len(parts) == 3 else ""
    return found


def main(config_h, library, stock):
    src = os.path.join(stock, "src")
    named = set()
    for folder in (src, os.path.join(src, "editline")):
        for name in os.listdir(folder):
            if name.endswith((".c", ".h")):
                with open(os.path.join(folder, name), encoding="utf-8", errors="replace") as f:
                    named.update(re.findall(r"[A-Za-z_]\w*", f.read()))

    ours, theirs = macros(config_h, src), macros(os.path.join(stock, "config.h"), src)
    compared = sorted(((set(ours) | set(theirs)) & named) - UNREAD)
    bad = 0
    for name in compared:
        same = ours.get(name) == theirs.get(name)
        if not same:
            bad += 1
        if not same or name.startswith("HAVE_"):
            print("%s %s: module %r, configure %r" % ("same" if same else "DIFF", name, ours.get(name), theirs.get(name)))

    with open(os.path.join(stock, "config.status"), encoding="utf-8") as f:
        status = f.read()
    symbols = subprocess.run(["nm", library], stdout=subprocess.PIPE, text=True).stdout
    defined = set(re.findall(r" [Tt] _?(\w+)$", symbols, re.M))
    if "el_init" not in defined:
        print("DIFF %s does not define el_init" % library)
        bad += 1
    for name in REPLACEMENTS:
        # An automake condition that holds has an empty _TRUE, and "#" where it doesn't.
        value = re.search(r'^S\["HAVE_%s_TRUE"\]="(#?)"$' % name.upper(), status, re.M)
        if value is None:
            print("DIFF config.status has no HAVE_%s_TRUE" % name.upper())
            bad += 1
            continue
        want, got = value.group(1) == "#", name in defined
        bad += want != got
        print("%s %s.c: %s by the module, %s by upstream" % (
            "same" if want == got else "DIFF", name,
            "compiled" if got else "left out", "compiled" if want else "left out"))

    print("config.h and replacement sources against upstream's ./configure: %d macros and %d sources, %s" % (
        len(compared), len(REPLACEMENTS), "%d DIFFERENT" % bad if bad else "all the same"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
