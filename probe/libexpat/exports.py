#!/usr/bin/env python3
"""Fail unless a shared library exports exactly the names in a list.

    python3 -I exports.py LIBRARY NAMES

NAMES holds one symbol a line. Here it is exports.txt: the 86 names that upstream's own libexpat.so
exports when CMake builds 2.11.0 on Linux with its symbol hiding on. LIBRARY is an ELF, Mach-O or PE
file, told apart by its first bytes, never by its name. ELF and Mach-O are read with nm (-D
--defined-only, and -gU, whose names lose C's leading underscore), a PE file's export table by this
script. Linkers' own marks in an ELF file (_init, _fini, __bss_start, _edata, _end) don't count.

Prints the names that are extra and missing, then one last line. Exit 0 when the two sets are the
same, 1 when they differ, 2 on a usage error, a file that can't be read, or a library that exports
nothing at all: that is a listing that failed, not an answer.
"""
import struct
import subprocess
import sys

LINKER = {"_init", "_fini", "__bss_start", "_edata", "_end"}
MACHO = (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe")


def nm(args, path):
    r = subprocess.run(["nm"] + args + [path], capture_output=True, text=True, check=True)
    return {ln.split()[-1] for ln in r.stdout.splitlines() if len(ln.split()) >= 3}


def pe_exports(data):
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("no PE signature")
    sections, optsize = struct.unpack_from("<H", data, pe + 6)[0], struct.unpack_from("<H", data, pe + 20)[0]
    opt = pe + 24
    if struct.unpack_from("<H", data, opt)[0] != 0x20B:
        raise ValueError("not PE32+")
    table = struct.unpack_from("<I", data, opt + 112)[0]
    if not table:
        return set()

    def offset(rva):
        for i in range(sections):
            size, start, rawsize, raw = struct.unpack_from("<IIII", data, opt + optsize + 40 * i + 8)
            if start <= rva < start + max(size, rawsize):
                return rva - start + raw
        raise ValueError("address %#x is in no section" % rva)

    head = offset(table)
    count, names = struct.unpack_from("<I", data, head + 24)[0], struct.unpack_from("<I", data, head + 32)[0]
    out = set()
    for i in range(count):
        at = offset(struct.unpack_from("<I", data, offset(names) + 4 * i)[0])
        out.add(data[at:data.index(b"\0", at)].decode("ascii"))
    return out


def main(argv):
    if len(argv) != 2:
        print("usage: exports.py LIBRARY NAMES")
        return 2
    try:
        with open(argv[1], encoding="ascii") as f:
            want = {ln.strip() for ln in f if ln.strip()}
        with open(argv[0], "rb") as f:
            data = f.read()
        if data[:4] == b"\x7fELF":
            kind, got = "ELF", {n.split("@")[0] for n in nm(["-D", "--defined-only"], argv[0])} - LINKER
        elif data[:4] in MACHO:
            kind, got = "Mach-O", {n[1:] if n.startswith("_") else n for n in nm(["-gU"], argv[0])}
        elif data[:2] == b"MZ":
            kind, got = "PE", pe_exports(data)
        else:
            raise ValueError("not an ELF, Mach-O or PE file")
    except (OSError, ValueError, struct.error, subprocess.CalledProcessError) as e:
        print("exports: CAN'T READ %s: %s" % (argv[0], e))
        return 2
    if not want or not got:
        print("exports: CAN'T READ: %d name(s) expected, %d exported by %s" % (len(want), len(got), argv[0]))
        return 2
    extra, missing = sorted(got - want), sorted(want - got)
    for title, names in (("exported, not upstream's", extra), ("upstream's, not exported", missing)):
        if names:
            print("exports: %s: %s" % (title, " ".join(names)))
    print("exports: %s, %s exports %d name(s): %d extra, %d missing against upstream's %d" % (
        "FAIL" if extra or missing else "OK", kind, len(got), len(extra), len(missing), len(want)))
    return 1 if extra or missing else 0


if __name__ == "__main__":
    # As in flags.py: an unexpected failure must not look like a wrong library.
    try:
        rc = main(sys.argv[1:])
    except Exception:
        import traceback
        traceback.print_exc(file=sys.stdout)
        print("exports: CAN'T READ: exports.py failed")
        rc = 2
    sys.exit(rc)
