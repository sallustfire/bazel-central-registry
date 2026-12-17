"""Reads `bazel aquery --output=jsonproto` of C/C++ compiles and fails unless the hermetic clang ran
every one, for the MinGW-w64 target.

Usage: compiles.py AQUERY_JSON [--require REPO,...]

Counts compiles per repository and configuration (target or exec), prints the compiler each
action runs and the target each names, and exits non-zero when:
- there are no compiles;
- any compile's program is not clang or clang++ from the llvm module's prebuilt toolchain
  repository (a host compiler, MSYS2's included, fails it);
- any compile does not name the target x86_64-w64-windows-gnu;
- htslib, or one of the dependencies it is built with here (zlib, bzip2, xz, libdeflate, tre),
  has no compile in the target configuration; with --require, each repository it names, in
  place of that list (samtools' and bcftools' rows name the tool too).

On a Windows runner the exec configuration is Windows too, so its compiles (genrule and checker
tools) must pass the same test. On a Linux dry run they are made by the host's compiler, for
Linux, and this check names them.

It reads the JSON listing, not the text one: the text listing's command-line form differs on
Windows. Where an action passes options in a parameter file, and the listing was made with
--include_param_files, the file's arguments count as the action's own.
"""
import collections
import json
import sys

# htslib and the libraries its config.h reports with --@htslib//:libcurl=false on Windows.
REQUIRED = ("htslib", "zlib", "bzip2", "xz", "libdeflate", "tre")
TRIPLE = "x86_64-w64-windows-gnu"
# The llvm module's prebuilt clang lives in a repository whose name holds this.
TOOLCHAIN_REPO = "llvm_toolchain_minimal"


def repo_of(label):
    head = label.split("//")[0].lstrip("@")
    return head.split("+")[0].split("~")[0] or "main"


def target_of(args):
    for i, a in enumerate(args):
        if a in ("-target", "--target") and i + 1 < len(args):
            return args[i + 1]
        if a.startswith("--target="):
            return a.split("=", 1)[1]
    return None


def hermetic(prog):
    p = prog.replace("\\", "/")
    base = p.rsplit("/", 1)[-1].lower()
    if base.endswith(".exe"):
        base = base[:-4]
    return base in ("clang", "clang++") and TOOLCHAIN_REPO in p


def main():
    args = sys.argv[1:]
    required = REQUIRED
    if len(args) == 3 and args[1] == "--require":
        required = tuple(r for r in args[2].split(",") if r)
    elif len(args) != 1:
        sys.exit("usage: compiles.py AQUERY_JSON [--require REPO,...]")
    with open(args[0], encoding="utf-8") as f:
        d = json.load(f)
    cfg = {c["id"]: c for c in d.get("configuration", [])}
    tgt = {t["id"]: t["label"] for t in d.get("targets", [])}
    n = collections.Counter()
    tools = collections.Counter()
    triples = collections.Counter()
    bad_tool = collections.Counter()
    bad_triple = collections.Counter()
    for a in d.get("actions", []):
        c = cfg[a["configurationId"]]
        kind = "exec" if c.get("isTool") or "-exec" in c.get("mnemonic", "") else "target"
        repo = repo_of(tgt[a["targetId"]])
        n[(repo, kind)] += 1
        args = list(a.get("arguments") or [""])
        for pf in a.get("paramFiles", []):
            args += pf.get("arguments", [])
        tools[(args[0], kind)] += 1
        t = target_of(args)
        triples[(t, kind)] += 1
        if not hermetic(args[0]):
            bad_tool[(repo, kind, args[0])] += 1
        if t != TRIPLE:
            bad_triple[(repo, kind, t)] += 1
    total = sum(n.values())
    repos = sorted({r for r, _ in n})
    print("C/C++ compiles: %d; per repository, target/exec: %s"
          % (total, ", ".join("%s %d/%d" % (r, n[(r, "target")], n[(r, "exec")]) for r in repos)))
    for (t, kind), k in sorted(tools.items()):
        print("  %d %s by %s" % (k, kind, t))
    for (t, kind), k in sorted(triples.items(), key=lambda x: (str(x[0][0]), x[0][1])):
        print("  %d %s for %s" % (k, kind, t))
    bad = []
    if total == 0:
        bad.append("no compiles found")
    for (repo, kind, prog), k in sorted(bad_tool.items()):
        bad.append("%d %s compiles of %s not by the hermetic clang: %s" % (k, kind, repo, prog))
    for (repo, kind, t), k in sorted(bad_triple.items(), key=lambda x: str(x[0])):
        bad.append("%d %s compiles of %s not for %s: %s" % (k, kind, repo, TRIPLE, t))
    missing = [r for r in required if not n[(r, "target")]]
    if missing:
        bad.append("no target compiles for: %s" % ", ".join(missing))
    if bad:
        for b in bad:
            print("::error::" + b)
        sys.exit(1)
    among = ("htslib's %d" % n[("htslib", "target")] if required == REQUIRED
             else ", ".join("%s %d" % (r, n[(r, "target")]) for r in required))
    print("The hermetic clang ran all %d compiles, for %s, %s among them; %d in the exec "
          "configuration" % (total, TRIPLE, among,
                             sum(k for (_, kind), k in n.items() if kind == "exec")))


if __name__ == "__main__":
    main()
