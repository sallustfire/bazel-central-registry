"""linkopts_on_link.py AQUERY: print how many autoconf_linkopts results the listed links name.

AQUERY is `bazel aquery --include_param_files --output=jsonproto` of CppLink actions. A result is the
response file NAME.flags, or under Microsoft's compilers the object compiled from NAME_pragma.c. Each
one counts once, and goes to standard error. Exit 2 if AQUERY holds no link at all, so that an empty
listing can't read as "none".
"""

import json
import sys

with open(sys.argv[1], encoding="utf-8") as f:
    actions = json.load(f).get("actions", [])
if not actions:
    print("linkopts_on_link.py: no link action in %s" % sys.argv[1], file=sys.stderr)
    sys.exit(2)
found = set()
for action in actions:
    args = list(action.get("arguments", []))
    for param_file in action.get("paramFiles", []):
        args += param_file.get("arguments", [])
    found |= {a for a in args if "linkopts.flags" in a or "linkopts_pragma" in a}
for a in sorted(found):
    print(a, file=sys.stderr)
print(len(found))
