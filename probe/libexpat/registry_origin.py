#!/usr/bin/env python3
"""Fail unless a module's registry files were read from one pinned registry commit.

    python3 -I registry_origin.py MODULE.bazel.lock PINNED_REGISTRY_URL NAME/VERSION

PINNED_REGISTRY_URL ends with the commit and a slash, as in
https://raw.githubusercontent.com/OWNER/REPO/COMMIT/. The lock file's registryFileHashes must hold
at least one file under modules/NAME/VERSION/ that was found, and every such file must come from
that URL. A registry that lacks the module records "not found" (or nothing) for it, which does not
count either way. Exit 0 when it holds, 1 when it doesn't, 2 on a usage error.
"""
import json
import sys


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[2].strip())
        return 2
    lock, want, entry = argv
    if not want.endswith("/"):
        print("registry_origin: the registry URL must end with a slash")
        return 2
    with open(lock, encoding="utf-8") as f:
        hashes = json.load(f).get("registryFileHashes", {})
    urls = sorted(u for u, v in hashes.items() if v and v != "not found" and "/modules/%s/" % entry in u)
    for u in urls:
        print(u)
    wrong = [u for u in urls if not u.startswith(want)]
    if not urls or wrong:
        print("registry_origin: FAIL, %s was not read from %s: %r" % (entry, want, wrong or "no entries"))
        return 1
    print("registry_origin: OK, %s: %d registry files, all from %s" % (entry, len(urls), want))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
