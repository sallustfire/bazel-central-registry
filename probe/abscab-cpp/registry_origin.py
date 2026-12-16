#!/usr/bin/env python3
"""registry_origin.py MODULE.bazel.lock REGISTRY_URL NAME/VERSION: where a module's files came from.

REGISTRY_URL is the pinned registry and ends with a slash, as in
https://raw.githubusercontent.com/OWNER/REPO/COMMIT/. The lock file's registryFileHashes must hold
at least one file of modules/NAME/VERSION/ that was found, and every one of them must come from
REGISTRY_URL. Exit 0 when that holds, 1 when it doesn't, 2 on a usage error.
"""
import json
import sys


def main(argv):
    if len(argv) != 3 or not argv[1].endswith("/"):
        print(__doc__.strip().splitlines()[0])
        return 2
    lock, want, entry = argv
    with open(lock, encoding="utf-8") as f:
        hashes = json.load(f).get("registryFileHashes", {})
    urls = sorted(u for u, v in hashes.items() if v and v != "not found" and "/modules/%s/" % entry in u)
    for u in urls:
        print(u)
    wrong = [u for u in urls if not u.startswith(want)]
    if not urls or wrong:
        print("registry_origin: FAIL, %s was not read from %s: %r" % (entry, want, wrong or "no entries"))
        return 1
    print("registry_origin: OK, %d files of %s, all from %s" % (len(urls), entry, want))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
