"""Reads `bazel aquery --output=jsonproto` of C compiles and fails unless cl.exe ran every one.

Usage: compiles.py AQUERY_JSON on|off

Counts compiles per repository and configuration (target or exec), prints the compiler each
action runs, and exits non-zero when:
- there are no compiles, or any compile's program is not cl.exe (clang-cl.exe included);
- htscodecs is not compiled in both the target and the exec configuration;
- with "on", bzip2 is not compiled in both; with "off", bzip2 is compiled in either.
"""
import collections
import json
import sys


def repo_of(label):
    head = label.split("//")[0].lstrip("@")
    return head.split("+")[0].split("~")[0] or "main"


def main():
    path, arm = sys.argv[1], sys.argv[2]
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
    if not (n[("htscodecs", "target")] and n[("htscodecs", "exec")]):
        bad.append("htscodecs not compiled in both configurations")
    bz = (n[("bzip2", "target")], n[("bzip2", "exec")])
    if arm == "on" and not all(bz):
        bad.append("bzip2 compiled %d/%d, wanted both with --@htscodecs//:bz2=true" % bz)
    if arm == "off" and any(bz):
        bad.append("bzip2 compiled %d/%d, wanted neither with --@htscodecs//:bz2=false" % bz)
    if bad:
        for b in bad:
            print("::error::" + b)
        sys.exit(1)
    print("cl.exe ran all %d C compiles; bzip2 %d/%d as the %s arm wants" % (total, bz[0], bz[1], arm))


if __name__ == "__main__":
    main()
