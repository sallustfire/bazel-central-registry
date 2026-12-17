"""autoconf_path.py AQUERY_JSON: check that rules_cc_autoconf's checks run with MSYS2's mingw64 bin
folder, C:\\msys64\\mingw64\\bin, on PATH, and ahead of the image's other GCC (C:\\mingw64\\bin).

rules_cc_autoconf runs each configure-style check as an action of its own (mnemonic CcAutoconfCheck)
that starts the toolchain's compiler. It gives the action the toolchain's environment with
ctx.configuration.default_shell_env laid over it, so Bazel's default action PATH replaces the PATH
that the MinGW-w64 toolchain's gcc_env feature sets for compiles and links. On Windows that default
is MSYS2's own folders and the Windows folders, then the Bazel server's PATH. MSYS2's GCC compiles only
with C:\\msys64\\mingw64\\bin on PATH: its cc1.exe, as.exe, ld.exe and collect2.exe import DLLs that
only that folder holds. Without it every check's compile fails, and the check reads as "no", not as
an error. A folder of another GCC ahead of it could lend those programs other builds of the DLLs.

Reads `bazel aquery --output=jsonproto` output. Exit 1 if it lists no CcAutoconfCheck action, or if
any of them has no PATH, a PATH without C:\\msys64\\mingw64\\bin, or one with C:\\mingw64\\bin ahead
of it. Prints the count."""
import json
import sys

WANT = "c:/msys64/mingw64/bin"
OTHER = "c:/mingw64/bin"


def norm(p):
    return p.strip().strip('"').replace("\\", "/").rstrip("/").lower()


def main(argv):
    if len(argv) != 1:
        print("usage: autoconf_path.py AQUERY_JSON")
        return 2
    try:
        with open(argv[0], encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print(f"autoconf_path: FAIL, cannot read {argv[0]}: {e}")
        return 1
    checks = [a for a in data.get("actions", []) if a.get("mnemonic") == "CcAutoconfCheck"]
    bad = []
    for a in checks:
        env = {e.get("key"): e.get("value", "") for e in a.get("environmentVariables", [])}
        path = env.get("PATH")
        if path is None:
            bad.append("no PATH")
            continue
        dirs = [norm(d) for d in path.split(";")]
        if WANT not in dirs:
            bad.append("PATH without C:\\msys64\\mingw64\\bin: " + path)
        elif OTHER in dirs and dirs.index(OTHER) < dirs.index(WANT):
            bad.append("C:\\mingw64\\bin ahead of C:\\msys64\\mingw64\\bin: " + path)
    for b in sorted(set(bad)):
        print("::error::CcAutoconfCheck with " + b)
    if not checks:
        print("autoconf_path: FAIL, no CcAutoconfCheck actions in the listing")
        return 1
    if bad:
        print(f"autoconf_path: FAIL, {len(bad)} of {len(checks)} CcAutoconfCheck actions without "
              "C:\\msys64\\mingw64\\bin on PATH ahead of any other GCC")
        return 1
    print(f"autoconf_path: OK, all {len(checks)} CcAutoconfCheck actions have "
          "C:\\msys64\\mingw64\\bin on PATH")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
