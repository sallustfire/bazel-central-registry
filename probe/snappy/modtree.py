"""modtree.py ARCHIVE ENTRY OUT: the module's source tree as the registry serves it, for the CI probe.

ARCHIVE is the downloaded source archive, ENTRY the registry entry's folder (modules/snappy/<version>
at the pinned commit), OUT a folder that must not exist yet. Checks, each printed: the archive's
integrity against source.json; every overlay file and patch on disk is listed and every listed one is
on disk, with its listed hash. Then unpacks the archive (strip_prefix), lays the overlay files in,
applies the patches in source.json's order with git apply (no fuzz, as Bazel applies them exactly),
and requires the tree's MODULE.bazel to equal the entry's. Exit 0 when all hold, 1 when one fails,
2 on a usage error.
"""

import base64
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile


def sri(data, algo):
    return "%s-%s" % (algo, base64.b64encode(hashlib.new(algo, data).digest()).decode())


def listed_files(folder):
    out = set()
    if os.path.isdir(folder):
        for root, _, files in os.walk(folder):
            for f in files:
                out.add(os.path.relpath(os.path.join(root, f), folder).replace(os.sep, "/"))
    return out


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[0])
        return 2
    archive, entry, out = argv
    if os.path.exists(out):
        print("modtree: %s exists already" % out)
        return 2
    src = json.load(open(os.path.join(entry, "source.json"), encoding="utf-8"))
    fails = 0
    data = open(archive, "rb").read()
    want = src["integrity"]
    got = sri(data, want.split("-", 1)[0])
    print("%s archive %s (source.json: %s)" % ("OK  " if got == want else "FAIL", got, want))
    fails += got != want
    for kind in ("overlay", "patches"):
        listed = src.get(kind, {})
        disk = listed_files(os.path.join(entry, kind))
        for n in sorted(disk - set(listed)):
            print("FAIL %s/%s is on disk but not listed" % (kind, n))
            fails += 1
        for n in sorted(set(listed) - disk):
            print("FAIL %s/%s is listed but not on disk" % (kind, n))
            fails += 1
        for n in sorted(set(listed) & disk):
            g = sri(open(os.path.join(entry, kind, n), "rb").read(), listed[n].split("-", 1)[0])
            print("%s %s/%s %s" % ("OK  " if g == listed[n] else "FAIL", kind, n, g))
            fails += g != listed[n]
    if fails:
        print("modtree: FAIL (%d), no tree written" % fails)
        return 1
    tmp = out + ".unpack"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    with tarfile.open(archive) as t:
        if hasattr(tarfile, "data_filter"):
            t.extractall(tmp, filter="data")
        else:
            t.extractall(tmp)
    os.rename(os.path.join(tmp, src.get("strip_prefix", "")), out)
    shutil.rmtree(tmp, ignore_errors=True)
    for n in src.get("overlay", {}):
        dest = os.path.join(out, n)
        os.makedirs(os.path.dirname(dest) or out, exist_ok=True)
        shutil.copyfile(os.path.join(entry, "overlay", n), dest)
        print("overlay %s" % n)
    # git apply outside any repository: the ceiling stops git from finding one above OUT.
    env = dict(os.environ, GIT_CEILING_DIRECTORIES=os.path.dirname(os.path.abspath(out)))
    for n in src.get("patches", {}):
        r = subprocess.run(["git", "-c", "core.autocrlf=false", "apply", "-p%d" % src.get("patch_strip", 0),
                            "--whitespace=nowarn", os.path.abspath(os.path.join(entry, "patches", n))],
                           cwd=out, env=env, capture_output=True, text=True)
        print("%s patch %s %s" % ("OK  " if r.returncode == 0 else "FAIL", n, (r.stdout + r.stderr).strip()))
        fails += r.returncode != 0
    same = open(os.path.join(out, "MODULE.bazel"), "rb").read() == open(os.path.join(entry, "MODULE.bazel"), "rb").read()
    print("%s the tree's MODULE.bazel equals the entry's" % ("OK  " if same else "FAIL"))
    fails += not same
    print("modtree: %s" % ("OK" if not fails else "FAIL (%d)" % fails))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
