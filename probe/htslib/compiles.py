"""Reads `bazel aquery --output=jsonproto` of htslib's C compiles and fails unless cl.exe ran every one.

Usage: compiles.py AQUERY_JSON

Counts compiles per repository and configuration (target or exec), prints the compiler each
action runs, and exits non-zero when:
- there are no compiles, or any compile's program is not cl.exe (clang-cl.exe included);
- htslib, or one of the dependencies it is built with here (zlib, bzip2, xz, libdeflate,
  htscodecs), has no compile in the target configuration.

It reads the JSON listing, not the text one: the text listing's command-line form differs on
Windows, where a count of `Command Line: (exec ` lines found none.
"""
import collections
import json
import sys

# htslib and the libraries its config.h reports under cl.exe with --@htslib//:libcurl=false.
REQUIRED = ("htslib", "zlib", "bzip2", "xz", "libdeflate", "htscodecs")


def repo_of(label):
    head = label.split("//")[0].lstrip("@")
    return head.split("+")[0].split("~")[0] or "main"


def main():
    path = sys.argv[1]
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    cfg = {c["id"]: c for c in d.get("configuration", [])}
    tgt = {t["id"]: t["label"] for t in d.get("targets", [])}
    n = collections.Counter()
    tools = collections.Counter()
    for a in d.get("actions", []):
        c = cfg[a["configurationId"]]
        kind = "exec" if c.get("isTool") or "-exec" in c.get("mnemonic", "") else "target"
        n[(repo_of(tgt[a["targetId"]]), kind)] += 1
        args = a.get("arguments") or [""]
        tools[args[0]] += 1
    total = sum(n.values())
    repos = sorted({r for r, _ in n})
    print("C compiles: %d; per repository, target/exec: %s"
          % (total, ", ".join("%s %d/%d" % (r, n[(r, "target")], n[(r, "exec")]) for r in repos)))
    for t, k in sorted(tools.items()):
        print("  %d by %s" % (k, t))
    bad = []
    if total == 0:
        bad.append("no C compiles found")
    not_cl = {t: k for t, k in tools.items() if t.replace("\\", "/").rsplit("/", 1)[-1].lower() != "cl.exe"}
    if not_cl:
        bad.append("%d compiles not by cl.exe: %s" % (sum(not_cl.values()), ", ".join(sorted(not_cl))))
    missing = [r for r in REQUIRED if not n[(r, "target")]]
    if missing:
        bad.append("no target compiles for: %s" % ", ".join(missing))
    if bad:
        for b in bad:
            print("::error::" + b)
        sys.exit(1)
    print("cl.exe ran all %d C compiles, htslib's %d among them" % (total, n[("htslib", "target")]))


if __name__ == "__main__":
    main()
