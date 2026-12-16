#!/usr/bin/env python3
"""hashgate.py REGISTRY MODULE VERSION BASE ARCHIVE [REV]: the registry entry against its bytes.

Reads the entry from git (REV, default HEAD), never from the working tree, and checks:
- the archive's hash against source.json's integrity;
- each overlay file and patch that source.json lists against its hash, and that the entry's
  overlay/ and patches/ folders hold exactly the listed files;
- the entry's MODULE.bazel against the archive's, once the overlay is laid in and every patch
  applied in order (patch -p<patch_strip> --fuzz=0), as the registry serves the module;
- that nothing changed between BASE and REV outside modules/MODULE/.
Prints one line per check, then "RESULT PASS" or "RESULT FAIL (n)". Exit 0, 1 on a failed check,
2 on a usage error.
"""
import base64
import hashlib
import io
import json
import os
import subprocess
import sys
import tarfile
import tempfile


def main(argv):
    if len(argv) not in (5, 6):
        print(__doc__.strip().splitlines()[0])
        return 2
    reg, mod, ver, base, archive = argv[:5]
    rev = argv[5] if len(argv) == 6 else "HEAD"
    entry = "modules/%s/%s" % (mod, ver)

    def git(*args, text=False):
        return subprocess.run(["git", "-C", reg] + list(args), capture_output=True, check=True,
                              text=text).stdout

    def show(path):
        return git("show", "%s:%s" % (rev, path))

    def listing(path, recursive):
        args = ["ls-tree", "--name-only"] + (["-r"] if recursive else []) + ["%s:%s" % (rev, path)]
        r = subprocess.run(["git", "-C", reg] + args, capture_output=True, text=True)
        return set(r.stdout.split()) if r.returncode == 0 else set()

    def sri(data, want):
        algo = want.split("-", 1)[0]
        return algo + "-" + base64.b64encode(hashlib.new(algo, data).digest()).decode()

    fails = 0

    def check(ok, text):
        nonlocal fails
        print(("OK   " if ok else "FAIL ") + text)
        fails += not ok

    src = json.loads(show(entry + "/source.json"))
    data = open(archive, "rb").read()
    got = sri(data, src["integrity"])
    check(got == src["integrity"], "archive %s (source.json: %s)" % (got, src["integrity"]))
    overlay = src.get("overlay", {})
    patches = src.get("patches", {})
    on_disk = listing(entry + "/overlay", True)
    patch_files = listing(entry + "/patches", False)
    for n in sorted(on_disk ^ set(overlay)):
        check(False, "overlay/%s is %s" % (n, "on disk, not listed" if n in on_disk else "listed, not on disk"))
    for n in sorted(patch_files ^ set(patches)):
        check(False, "patches/%s is %s" % (n, "on disk, not listed" if n in patch_files else "listed, not on disk"))
    with tempfile.TemporaryDirectory() as tmp:
        with tarfile.open(fileobj=io.BytesIO(data)) as tar:
            tar.extractall(tmp, filter="data")
        root = os.path.join(tmp, src.get("strip_prefix", ""))
        for n, want in sorted(overlay.items()):
            if n not in on_disk:
                continue
            b = show("%s/overlay/%s" % (entry, n))
            check(sri(b, want) == want, "overlay/%s %s" % (n, want))
            dest = os.path.join(root, n)
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, "wb") as f:
                f.write(b)
        for n, want in patches.items():
            if n not in patch_files:
                continue
            b = show("%s/patches/%s" % (entry, n))
            check(sri(b, want) == want, "patches/%s %s" % (n, want))
            r = subprocess.run(["patch", "-p%d" % src.get("patch_strip", 0), "--fuzz=0", "-s"],
                               input=b, cwd=root, capture_output=True)
            check(r.returncode == 0, "patches/%s applies%s" % (n, "" if r.returncode == 0 else
                                                               ": " + (r.stdout + r.stderr).decode()))
        with open(os.path.join(root, "MODULE.bazel"), "rb") as f:
            same = f.read() == show(entry + "/MODULE.bazel")
        check(same, "the entry's MODULE.bazel equals the served source's")
    changed = git("diff", "--no-renames", "--name-only", "%s..%s" % (base, rev), text=True).split()
    outside = [p for p in changed if not p.startswith("modules/%s/" % mod)]
    check(not outside, "%d paths changed since %s, outside modules/%s/: %s" % (len(changed), base[:8], mod, outside))
    print("RESULT", "PASS" if not fails else "FAIL (%d)" % fails)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
