"""Fails unless HDF5 2.3.1's dt_arith stops the same way under MSYS2's MinGW-w64 GCC whether upstream's own CMake
built it or the module did: with Windows' STATUS_ILLEGAL_INSTRUCTION (0xC000001D) while it tests conversions from
_Float16, at a ud2 that GCC put in the test program.

Usage: dt_arith_trap.py OBJDUMP UPSTREAM_EXE MODULE_EXE

Why it traps: test/dt_arith.c's my_isnan() calls isnan() on an H5__Float16. mingw-w64's math.h defines isnan() as a
choice by the argument's type (float, double, long double and the decimal floats) whose last arm is
__builtin_trap(), and GCC, which has _Float16 on x86-64 MinGW-w64, compiles that arm to ud2. MSVC has no _Float16,
and the llvm module's clang leaves H5_HAVE__FLOAT16 unset, so only the mingw-gcc row reaches it. The module builds
HDF5's sources unchanged, so the probe leaves H5TEST-dt_arith out of that row's test run and runs this instead.

Exits 0 while both programs stop with that code right after the same "Testing ... _Float16 ..." line, each with a ud2
in a function of its own (not the C runtime's __mingw_ ones, which every MinGW-w64 program carries). Exits 1 when both
pass (then the exclusion has had its day: run H5TEST-dt_arith on the row again, and drop this step), when only the
module's traps (then the fault is the module's), or when either stops another way. Exits 2 on a usage error.
"""
import os
import re
import subprocess
import sys
import tempfile

STATUS_ILLEGAL_INSTRUCTION = 0xC000001D
FUNC = re.compile(r"^[0-9a-f]+ <(.+)>:$")


def ud2_functions(objdump, exe):
    """The functions of EXE that hold a ud2, less the C runtime's."""
    out = subprocess.run([objdump, "-d", exe], capture_output=True, text=True, errors="replace", check=True).stdout
    found, fn = set(), None
    for line in out.splitlines():
        m = FUNC.match(line.strip())
        if m:
            fn = m.group(1)
        elif "\tud2" in line and fn and not fn.startswith("__mingw_"):
            found.add(fn)
    return sorted(found)


def run(exe):
    """Runs EXE in a fresh folder; returns its exit code as Windows gives it (unsigned) and its last output line."""
    with tempfile.TemporaryDirectory() as d:
        p = subprocess.run([exe], cwd=d, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=1800)
    lines = [x for x in p.stdout.decode("utf-8", "replace").replace("\r", "").split("\n") if x.strip()]
    return p.returncode & 0xFFFFFFFF, (lines[-1].strip() if lines else "")


def trapped(rc, last, ud2):
    return rc == STATUS_ILLEGAL_INSTRUCTION and last.startswith("Testing") and "_Float16" in last and bool(ud2)


def main():
    if len(sys.argv) != 4:
        print("usage: dt_arith_trap.py OBJDUMP UPSTREAM_EXE MODULE_EXE")
        return 2
    objdump, exes = sys.argv[1], {"upstream's CMake build": sys.argv[2], "the module's build": sys.argv[3]}
    for e in [objdump] + list(exes.values()):
        if not os.path.isfile(e):
            print("dt_arith_trap: NO SUCH FILE %s" % e)
            return 2
    got, passed, at = {}, {}, {}
    for who, exe in exes.items():
        ud2 = ud2_functions(objdump, exe)
        rc, last = run(exe)
        got[who], passed[who], at[who] = trapped(rc, last, ud2), rc == 0, last
        print("%s: %s" % (who, exe))
        print("  exit code 0x%08X (%d); last line: %s" % (rc, rc - (1 << 32) if rc >= 1 << 31 else rc, last[:200]))
        print("  functions with a ud2, less the C runtime's: %s" % (", ".join(ud2) or "none"))
    up, mod = got["upstream's CMake build"], got["the module's build"]
    if up and mod and len(set(at.values())) == 1:
        print("OK: upstream's own dt_arith traps as the module's does (0xC000001D, testing _Float16): the defect is "
              "upstream's (my_isnan's isnan() on _Float16 under mingw-w64's math.h)")
        return 0
    if up and mod:
        print("FAILED: both dt_arith programs trap, but while testing different conversions: read both above")
    elif all(passed.values()):
        print("FAILED: both dt_arith programs pass now: run H5TEST-dt_arith on the mingw-gcc row again (drop its "
              "exclusion in hdf5-probe-rows.yml) and drop this step")
    elif not up and not mod:
        print("FAILED: neither dt_arith stops at the _Float16 trap, and they don't both pass: read both above")
    elif mod:
        print("FAILED: the module's dt_arith traps and upstream's does not: the fault is the module's")
    else:
        print("FAILED: upstream's dt_arith traps and the module's stops otherwise: read both above")
    return 1


if __name__ == "__main__":
    sys.exit(main())
