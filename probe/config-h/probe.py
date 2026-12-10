"""The config.h probe's steps. The workflow calls them; they run alike on Linux, macOS and Windows.

  probe.py trees MODULE...   Fetch each module from the pinned registries, copy it out as a base
                             tree, and make the variants: own header plus root copy (htslib,
                             samtools), root header (htscodecs), own header only (htslib, the
                             control), and copies of the first with the decoys planted.
  probe.py row NAME ...      One row: a fresh consumer with its own output base, the modules
                             overridden to variant trees, built, then checked for which config.h
                             every compile of each module read; optionally its tests.

Which header a compile read comes from Bazel's own record of it: the inputs it discovered for each
compile, from the compiler's dependency file (.d) under GCC and Clang and from /showIncludes under
cl.exe. `bazel dump --action_cache` prints them. Where .d files exist (Linux, macOS), the
config.h, config_vars.h and version.h entries of each compile's record are checked against those
of its .d file too; the rest of the record is not compared. A compile that read a header it did not
declare fails with Bazel's "undeclared inclusion" error, which names the header; the control row
reads those.

Which source each compile was, and its include search list, come from `bazel aquery`. Under
cl.exe the query gives a compile's command line only as [compiler, "@<object>.params"], as
rules_cc's MSVC toolchain turns compiler_param_file on; the probe then reads that params file from
the execution root, where Bazel wrote it for the compile. A compile of a checked module whose
params file is not there fails the module. The query as Bazel printed it, and each params file
read, are shown in folded groups of the log.

A header belongs to the module whose repository holds it, external/<module>+ in its path. Where
the toolchain turns shorten_virtual_includes on, as Bazel 9's Windows toolchain does, a target's
virtual include folder is bin/_virtual_includes/<hex> instead, with no module in its path: rules_cc
names it "%x" % hash("external/<repo>/<package>/<name>"), Starlark's hash being Java's
String.hashCode. A second query, of the links Bazel makes into virtual include folders, gives the
targets that own such folders; the probe computes each target's folder name the same way, and gives
a folder to a module only where exactly one target's name hashes to it and every link into it is
that target's. Any other such folder belongs to no module, so a read in it that a bare #include
could reach counts as another module's.

In a decoy row every compile must have the decoys' root on its search list, but for one the decoys
could not be planted in: a compile of a rule that is not a cc_library, cc_binary or cc_test (where
the decoys go), with nothing but its own module's folders on its search list, as rules_cc_autoconf's
linkopts compile under cl.exe has. No other module's header can reach such a compile; the row names
each one.

Environment, set by the workflow:
  PROBE_WORK        a short work folder (Windows paths are short-lived things)
  PROBE_REGISTRIES  registry URLs, first first, space-separated
  PROBE_FLAGS       flags for every build, test and aquery (space-separated)
  PROBE_TEST_FLAGS  flags for tests only
  PROBE_STARTUP     extra startup flags, PROBE_RC extra .bazelrc lines (";"-separated), if any
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.environ.get("PROBE_WORK", "")
VERSIONS = {"htslib": "1.25", "htscodecs": "1.6.7", "samtools": "1.25"}
# The variants, each a diff against the module as the registry serves it.
DIFFS = {
    "htslib-R": ("htslib", "htslib-own-header-plus-root.diff"),
    "htslib-A": ("htslib", "htslib-own-header-only.diff"),
    "htscodecs-B": ("htscodecs", "htscodecs-root-header.diff"),
    "samtools-R": ("samtools", "samtools-own-header-plus-root.diff"),
}
# Planted first in deps of every target that compiles a source file.
DECOYS = [
    "@cfg_decoy//:root_hdr",
    "@cfg_decoy//:root_ver",
    "@cfg_decoy//:root_src",
    "@cfg_decoy//:vinc",
    "@cfg_decoy//:incl",
    "@cfg_decoy//:leaky",
    "@cfg_decoy//:txt",
]
COMPILING = ("cc_library", "cc_binary", "cc_test", "own_config_cc_binary", "own_config_cc_test")
# The rule classes those calls make, as the compile query names a compile's owner.
PLANTED_RULES = ("cc_library", "cc_binary", "cc_test")
TRACKED = ("config.h", "config_vars.h", "version.h")
DIRECT = re.compile(r'^\s*#\s*include\s*[<"]config\.h[>"]', re.M)


def log(msg=""):
    print(msg, flush=True)


def summary(lines):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")


def posix(p):
    return p.replace("\\", "/")


def bazelisk():
    b = shutil.which("bazelisk")
    if not b:
        sys.exit("::error::bazelisk is not on PATH")
    return b


def cmd_safe(prog, args):
    """Stops the row if cmd.exe could rewrite an argument on its way to Bazel.

    On the Windows image bazelisk is npm's bazelisk.cmd, which Windows runs through cmd.exe.
    Python writes the command line by its own rules (subprocess.list2cmdline): it puts an
    argument that holds a space or tab, or is empty, in double quotes, writes a " inside an
    argument as \\", and leaves the rest bare. cmd.exe reads that line by its own rules: it
    expands % anywhere, quoted or not (and ! where delayed expansion is on); outside quotes it
    takes & | < > as operators and ^ as an escape; each " switches its quoting on or off, as
    it doesn't honour the backslash before one; and a line feed ends the command.

    So the row stops if an argument holds % ! " a line feed or a carriage return anywhere, or
    holds & | < > or ^ and no space or tab. With no " in any argument, the only quotes on the
    line are the pairs Python writes, and each & | < > ^ that is left sits inside one."""
    if os.name != "nt" or not prog.lower().endswith((".cmd", ".bat")):
        return
    for x in args:
        if re.search(r'[%!"\n\r]', x) or (x and not re.search(r"[ \t]", x) and re.search(r"[&|<>^]", x)):
            sys.exit("::error::bazelisk is the batch file %s, and cmd.exe could rewrite the argument %r" % (prog, x))


def startup(name):
    return ["--nosystem_rc", "--nohome_rc",
            "--output_user_root=" + posix(os.path.join(WORK, "b")),
            "--output_base=" + posix(os.path.join(WORK, "o", name))] + flags("PROBE_STARTUP")


def bazel(name, cwd, args, out, show=True, split=False):
    """Runs Bazel in the output base NAME, keeps its output in OUT, shows it in a folded group.

    With split, OUT holds standard output alone and OUT.err the rest (a query's JSON, say)."""
    cmd = [bazelisk()] + startup(name) + args
    cmd_safe(cmd[0], cmd[1:])
    t0 = time.time()
    with open(out, "wb") as f:
        if split:
            with open(out + ".err", "wb") as e:
                rc = subprocess.call(cmd, cwd=cwd, stdout=f, stderr=e)
        else:
            rc = subprocess.call(cmd, cwd=cwd, stdout=f, stderr=subprocess.STDOUT)
    text = open(out, "rb").read().decode("utf-8", "replace").replace("\r\n", "\n")
    with open(out, "w", encoding="utf-8") as f:
        f.write(text)
    if show:
        log("::group::bazel %s (exit %d, %.0f s)" % (" ".join(args[:1] + [a for a in args[1:] if not a.startswith("--")][:6]), rc, time.time() - t0))
        log(text)
        log("::endgroup::")
    return rc, text


def flags(var):
    return [f for f in os.environ.get(var, "").split() if f]


def write_consumer(d, overrides, decoy):
    os.makedirs(d, exist_ok=True)
    lines = ['module(name = "config_h_probe")']
    for m, tree in overrides.items():
        lines.append('bazel_dep(name = "%s", version = "%s")' % (m, VERSIONS[m]))
        lines.append('local_path_override(module_name = "%s", path = "%s")' % (m, posix(tree)))
    if decoy:
        lines.append('local_path_override(module_name = "cfg_decoy", path = "%s")' % posix(os.path.join(HERE, "decoy")))
    with open(os.path.join(d, "MODULE.bazel"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(d, "BUILD.bazel"), "w", encoding="utf-8") as f:
        f.write("# empty\n")
    rc = ["common --registry=%s" % r for r in os.environ["PROBE_REGISTRIES"].split()]
    rc += [
        "common --lockfile_mode=update",
        "common --repository_cache=%s" % posix(os.path.join(WORK, "rc")),
        "build --verbose_failures --color=no --curses=no",
    ]
    rc += [l.strip() for l in os.environ.get("PROBE_RC", "").split(";") if l.strip()]
    with open(os.path.join(d, ".bazelrc"), "w", encoding="utf-8") as f:
        f.write("\n".join(rc) + "\n")


# ---------------------------------------------------------------------------------------------
# trees

def apply_diff(tree, diff):
    env = dict(os.environ, GIT_CEILING_DIRECTORIES=posix(os.path.dirname(tree)))
    for extra in (["--check"], []):
        r = subprocess.run(["git", "-c", "core.autocrlf=false", "apply", "-p1"] + extra + [diff],
                           cwd=tree, env=env, capture_output=True, text=True)
        if r.returncode:
            sys.exit("::error::%s does not apply to %s:\n%s%s" % (os.path.basename(diff), tree, r.stdout, r.stderr))


def call_blocks(s):
    """(start, end) of each top-level call of a compiling rule, end at its closing parenthesis."""
    for m in re.finditer(r"^(%s)\(\n" % "|".join(COMPILING), s, re.M):
        depth, i = 0, m.end() - 2
        while True:
            c = s[i]
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    yield m.start(), i
                    break
            elif c == '"':
                i = s.index('"', i + 1)
            elif c == "#":
                i = s.index("\n", i)
            i += 1


def plant(tree):
    """Puts DECOYS first in deps of every target that compiles a source; returns how many."""
    n = 0
    for root, dirs, files in os.walk(tree):
        dirs[:] = [d for d in dirs if d != "bcr_test"]
        if "BUILD.bazel" not in files:
            continue
        path = os.path.join(root, "BUILD.bazel")
        s = open(path, encoding="utf-8").read()
        out, last = [], 0
        for a, b in call_blocks(s):
            body = s[a:b]
            if not re.search(r"^    srcs = ", body, re.M):
                continue
            labels = "[%s]" % ", ".join('"%s"' % d for d in DECOYS)
            m = re.search(r"^    deps = ", body, re.M)
            if m:
                body = body[:m.end()] + labels + " + " + body[m.end():]
            else:
                nm = re.search(r'^    name = "[^"]+",\n', body, re.M)
                body = body[:nm.end()] + "    deps = %s,\n" % labels + body[nm.end():]
            out.append(s[last:a] + body)
            last = b
            n += 1
        if out:
            with open(path, "w", encoding="utf-8") as f:
                f.write("".join(out) + s[last:])
    mod = os.path.join(tree, "MODULE.bazel")
    s = open(mod, encoding="utf-8").read()
    if "cfg_decoy" not in s:
        s = s.replace('bazel_dep(name = "bazel_skylib"', 'bazel_dep(name = "cfg_decoy", version = "0")\nbazel_dep(name = "bazel_skylib"', 1)
        assert "cfg_decoy" in s, mod
        with open(mod, "w", encoding="utf-8") as f:
            f.write(s)
    return n


def cmd_trees(modules):
    t = os.path.join(WORK, "t")
    os.makedirs(t, exist_ok=True)
    fetch = os.path.join(WORK, "r", "fetch")
    write_consumer(fetch, {}, False)
    with open(os.path.join(fetch, "MODULE.bazel"), "a", encoding="utf-8") as f:
        for m in modules:
            f.write('bazel_dep(name = "%s", version = "%s")\n' % (m, VERSIONS[m]))
    rc, _ = bazel("fetch", fetch, ["fetch"] + ["--repo=@%s" % m for m in modules], os.path.join(fetch, "fetch.log"))
    if rc:
        sys.exit("::error::fetching %s failed" % ", ".join(modules))
    _, ob = bazel("fetch", fetch, ["info", "output_base"], os.path.join(fetch, "info.log"), show=False, split=True)
    ob = ob.strip().splitlines()[-1].strip()
    for m in modules:
        src = [os.path.join(ob, "external", m + s) for s in ("+", "~") if os.path.isdir(os.path.join(ob, "external", m + s))]
        if not src:
            sys.exit("::error::no fetched tree for %s under %s" % (m, ob))
        dst = os.path.join(t, m + "-base")
        shutil.rmtree(dst, ignore_errors=True)
        shutil.copytree(src[0], dst, ignore=shutil.ignore_patterns("MODULE.bazel.lock"))
        log("%s: fetched tree copied from %s, %d files" % (m, src[0], sum(len(f) for _, _, f in os.walk(dst))))
    bazel("fetch", fetch, ["shutdown"], os.path.join(fetch, "shutdown.log"), show=False)
    for v, (m, diff) in sorted(DIFFS.items()):
        if m not in modules:
            continue
        dst = os.path.join(t, v)
        shutil.rmtree(dst, ignore_errors=True)
        shutil.copytree(os.path.join(t, m + "-base"), dst)
        apply_diff(dst, os.path.join(HERE, "diffs", diff))
        log("%s: %s applied" % (v, diff))
    for v in ("htslib-R", "samtools-R"):
        if v.split("-")[0] not in modules:
            continue
        dst = os.path.join(t, v + "D")
        shutil.rmtree(dst, ignore_errors=True)
        shutil.copytree(os.path.join(t, v), dst)
        log("%sD: decoys planted first in deps of %d compiling targets" % (v, plant(dst)))


# ---------------------------------------------------------------------------------------------
# reads

def parse_action_cache(text):
    """{output exec path: [discovered input exec paths]} from `bazel dump --action_cache`.

    Bazel 9 prints `  N -> PATH`, key lines `  key = value`, and `  discoveredInputPaths =` with
    the paths beneath it; Bazel 7 prints `N, PATH:`, key lines, and the paths as bare lines.
    """
    recs, cur, inside = {}, None, False
    for line in text.splitlines():
        if line.startswith("Action cache ("):
            inside = True
            continue
        if not inside:
            continue
        if line.startswith("String indexer"):
            break
        m = re.match(r"^\s*\d+ -> (\S+)\s*$", line) or re.match(r"^\d+, (\S+):\s*$", line)
        if m:
            cur = recs.setdefault(m.group(1), [])
            continue
        s = line.strip()
        if cur is None or not s or " =" in s or s.endswith("="):
            continue
        cur.append(posix(s))
    return recs


# What Bazel's params-file writer escapes with a backslash (GccParamFileEscaper). It writes a
# compile's params file that way on every platform, Windows too, one argument a line.
GCC_ESCAPED = "'\"\\ \t\r\n\f\v"


def gcc_params(text):
    """The arguments of TEXT read as Bazel writes a compile's params file, or None if TEXT is not
    in that form: one argument a line; each of ' " \\ space, tab, CR, LF, FF and VT behind a
    backslash, and no other backslash; '' alone on its line for an empty argument."""
    raws, cur, i = [], [], 0
    while i < len(text):
        c = text[i]
        if c == "\\":
            if i + 1 == len(text) or text[i + 1] not in GCC_ESCAPED:
                return None
            cur.append(text[i:i + 2])
            i += 2
        elif c == "\n":
            raws.append("".join(cur))
            cur = []
            i += 1
        else:
            cur.append(c)
            i += 1
    if cur:
        raws.append("".join(cur))
    args = []
    for r in raws:
        if r == "''":
            args.append("")
        elif not r or re.search(r"(?<!\\)['\" \t\r\f\v]", r.replace("\\\\", "")):
            return None
        else:
            args.append(re.sub(r"\\(.)", r"\1", r, flags=re.S))
    return args


def msvc_params(text):
    """The arguments of TEXT read as cl.exe reads a command line or response file: blanks part
    arguments outside double quotes; 2n backslashes before a " give n and the " quotes, 2n+1 give
    n and a literal "; other backslashes are literal; "" inside quotes is a literal "."""
    args, cur, have, inq, i = [], [], False, False, 0
    while i < len(text):
        c = text[i]
        if c == "\\":
            j = i
            while j < len(text) and text[j] == "\\":
                j += 1
            if j < len(text) and text[j] == '"':
                cur.append("\\" * ((j - i) // 2))
                if (j - i) % 2:
                    cur.append('"')
                    j += 1
            else:
                cur.append("\\" * (j - i))
            have, i = True, j
        elif c == '"':
            if inq and text[i + 1:i + 2] == '"':
                cur.append('"')
                i += 1
            else:
                inq = not inq
            have, i = True, i + 1
        elif c in " \t\r\n" and not inq:
            if have:
                args.append("".join(cur))
            cur, have, i = [], False, i + 1
        else:
            cur.append(c)
            have, i = True, i + 1
    if have:
        args.append("".join(cur))
    return args


def read_params(path):
    """(arguments, form) of the params file at PATH: Bazel's form if it reads as one, else cl.exe's."""
    text = open(path, "rb").read().decode("utf-8", "replace")
    if text.startswith("\ufeff"):
        text = text[1:]
    args = gcc_params(text)
    return (args, "Bazel's") if args is not None else (msvc_params(text), "cl.exe's")


def artifact_paths(d):
    """{artifact id: exec path} of a query's JSON."""
    frags = {f["id"]: f for f in d.get("pathFragments", [])}

    def fpath(i):
        parts = []
        while i:
            f = frags[i]
            parts.append(f["label"])
            i = f.get("parentId")
        return "/".join(reversed(parts))

    return {a["id"]: fpath(a["pathFragmentId"]) for a in d.get("artifacts", [])}


def parse_aquery(path, execroot=""):
    """{primary output exec path: (source exec path, [argument], params, owner)} of every C/C++
    compile.

    Where the query gives a compile's command line as [compiler, "@<object>.params"] and no
    paramFiles (rules_cc's MSVC toolchain turns compiler_param_file on, so every cl.exe compile is
    so), the arguments are read from that params file in EXECROOT, where Bazel wrote it before the
    compile ran. PARAMS is None for a command line the query gave whole, else (params file exec
    path, form), with form None if the file is not there. OWNER is (label, rule class) of the
    target the compile belongs to, each None if the query does not say."""
    d = json.load(open(path, encoding="utf-8"))
    arts = artifact_paths(d)
    targets = {t["id"]: t for t in d.get("targets", [])}
    classes = {r["id"]: r["name"] for r in d.get("ruleClasses", [])}
    out = {}
    for a in d.get("actions", []):
        if a.get("mnemonic") != "CppCompile":
            continue
        args = list(a.get("arguments", []))
        params = None
        if a.get("paramFiles"):
            # A compile whose params file the query printed: its contents too.
            for pf in a["paramFiles"]:
                args += pf.get("arguments", [])
        else:
            whole = []
            for k, x in enumerate(args):
                if k and x.startswith("@") and len(x) > 1 and params is None:
                    f = os.path.join(execroot, x[1:]) if execroot else ""
                    if f and os.path.isfile(f):
                        got, form = read_params(f)
                        whole += got
                    else:
                        whole.append(x)
                        form = None
                    params = (posix(x[1:]), form)
                else:
                    whole.append(x)
            args = whole
        args = [posix(x) for x in args]
        outs = [arts[i] for i in a.get("outputIds", [])]
        prim = arts.get(a.get("primaryOutputId")) or next((o for o in outs if re.search(r"\.(o|obj)$", o)), None)
        src = None
        for i, x in enumerate(args[:-1]):
            if x in ("-c", "/c"):
                src = args[i + 1]
        t = targets.get(a.get("targetId")) or {}
        if prim:
            out[prim] = (src, args, params, (t.get("label"), classes.get(t.get("ruleClassId"))))
    return out


def java_hash_hex(s):
    """Java's String.hashCode of S, as Integer.toHexString prints it."""
    h = 0
    for c in s:
        h = (31 * h + ord(c)) & 0xFFFFFFFF
    return "%x" % h


def virtual_path(label):
    """The path rules_cc hashes to name LABEL's virtual include folder: its package's source path
    ("external/<repo>/<package>", or "<package>" in the main repository) and its name."""
    m = re.match(r"^@{0,2}([^/]*)//([^:]*):(.+)$", label or "")
    if not m:
        return None
    repo, pkg, name = m.groups()
    return "/".join((["external", repo] if repo else []) + ([pkg] if pkg else []) + [name])


def parse_links(path):
    """({hex: module}, [line]) from the query of the links Bazel makes into virtual include folders.

    A folder bin/_virtual_includes/<hex> goes to a module only where exactly one target of the
    query has a name that hashes to <hex>, and every link into the folder is that target's; the
    module is that target's repository's. The lines say which folders were given, and which not."""
    d = json.load(open(path, encoding="utf-8"))
    arts = artifact_paths(d)
    targets = {t["id"]: t.get("label") for t in d.get("targets", [])}
    named = {}
    for label in set(targets.values()):
        p = virtual_path(label)
        if p:
            named.setdefault(java_hash_hex(p), set()).add(label)
    linked = {}
    for a in d.get("actions", []):
        for i in a.get("outputIds", []):
            m = HASHED_DIR.search(arts.get(i, ""))
            if m:
                linked.setdefault(m.group(1), set()).add(targets.get(a.get("targetId")))
    got, lines = {}, []
    for hx in sorted(linked):
        owners, names = linked[hx], named.get(hx, set())
        if len(names) == 1 and owners == names:
            label = next(iter(names))
            mod = module_of(virtual_path(label))
            if mod:
                got[hx] = mod
                lines.append("%s = %s (%s)" % (hx, label, mod))
                continue
        lines.append("%s NOT given to a module: linked by %s, named by %s"
                     % (hx, ", ".join(sorted(str(x) for x in owners)), ", ".join(sorted(names)) or "no target"))
    return got, lines


def search_list(args):
    """The include search list a compile's command line gives, in order: (flag, folder)."""
    out, i = [], 0
    while i < len(args):
        x = args[i]
        if x in ("-iquote", "-I", "-isystem", "/I", "/external:I") and i + 1 < len(args):
            out.append((x, args[i + 1]))
            i += 2
            continue
        for p in ("/external:I", "/I", "-I", "-isystem", "-iquote"):
            if x.startswith(p) and len(x) > len(p):
                out.append((p, x[len(p):]))
                break
        i += 1
    return out


def posixnorm(p):
    return posix(os.path.normpath(posix(p))).replace("\\", "/")


def nopic(o):
    return re.sub(r"\.pic\.o$", ".o", o)


def bare(p, roots):
    """Whether header P sits where a bare #include of its name finds it: in a folder on the
    compile's search list, at a repository root, or among the decoys."""
    d = posixnorm(p).rsplit("/", 1)[0]
    return (d in roots or "cfg_decoy" in p
            or re.search(r"(^|/)external/[^/]+$", d) is not None)


# {hex: module} of the virtual include folders named by a hash, bin/_virtual_includes/<hex>, from
# the query of their links (parse_links); cmd_row fills it before any check.
HASHED = {}
HASHED_DIR = re.compile(r"(?:^|/)bin/_virtual_includes/([0-9a-f]+)(?:/|$)")


def module_of(path):
    h = HASHED_DIR.search(path)
    if h:
        return HASHED.get(h.group(1))
    m = re.search(r"(?:^|/)external/([A-Za-z0-9_.-]+)[+~]", path)
    return m.group(1) if m else None


SAMPLES = ("hts.c", "bam_sort.c", "rANS_static.c")


def search_line(mod, src, sl):
    """One line: where a compile's own root copy, its own include folder, the decoys' root and
    htscodecs' root stand in its search list."""
    keys = []
    for i, (f, d) in enumerate(sl):
        tag = None
        if re.search(r"(^|/)external/cfg_decoy[+~]$", d):
            tag = "decoys' root"
        elif re.search(r"bin/external/%s[+~]$" % re.escape(mod), d):
            tag = "own generated root"
        elif re.search(r"external/%s[+~]/.*_virtual_includes/" % re.escape(mod), d):
            tag = "own include folder"
        elif HASHED_DIR.search(d) and module_of(d) == mod:
            tag = "own include folder, named by a hash"
        elif mod != "htscodecs" and re.search(r"bin/external/htscodecs[+~]$", d):
            tag = "htscodecs' generated root"
        if tag:
            keys.append("%d. %s%s (%s)" % (i + 1, f, d, tag) if f.startswith("/") else "%d. %s %s (%s)" % (i + 1, f, d, tag))
    return "%s: search list of %s, %d entries: %s" % (mod, src, len(sl), "; ".join(keys[:8]) or "none of those folders")


def params_line(aq, recs):
    """One line: how many compiles' command lines came from params files, and in which form."""
    pf = [(o, v[2]) for o, v in aq.items() if v[2]]
    if not pf:
        return "command lines: all %d given whole by the query" % len(aq)
    forms = {}
    for _, (_, form) in pf:
        forms[form or "not found"] = forms.get(form or "not found", 0) + 1
    ran = [form for o, (_, form) in pf if o in recs]
    return ("command lines: %d of %d in params files (%s); of the %d compiles Bazel recorded, %d params files read, %d not found"
            % (len(pf), len(aq), ", ".join("%s %d" % kv for kv in sorted(forms.items())),
               len(ran), sum(1 for f in ran if f), sum(1 for f in ran if not f)))


def show_query(d, aq, execroot):
    """Shows the compile query as Bazel printed it, and each params file it points to as found on
    disk, in folded groups of the log."""
    path = os.path.join(d, "aquery.json")
    if os.path.isfile(path):
        text = open(path, encoding="utf-8", errors="replace").read()
        log("::group::compile query as Bazel printed it (aquery.json, %d bytes)" % len(text))
        log(text)
        log("::endgroup::")
    pf = sorted({v[2] for v in aq.values() if v[2]})
    if pf:
        log("::group::params files of the compile query (%d)" % len(pf))
        for rel, form in pf:
            if form:
                text = open(os.path.join(execroot, rel), "rb").read().decode("utf-8", "replace")
                log("--- %s (read in %s form):\n%s" % (rel, form, text.rstrip("\n")))
            else:
                log("--- %s: not found" % rel)
        log("::endgroup::")


def check_module(mod, tree, recs, aq, execroot, decoy, root=""):
    """Checks every compile of MOD that Bazel ran; returns (ok, lines).

    EXECROOT is given only where .d files exist; ROOT, the execution root, always (it holds the
    sources that the build generated)."""
    pat = re.compile(r"^bazel-out/[^/]+/bin/external/%s[+~]/(?:.*/)?_objs/.+\.(o|obj)$" % re.escape(mod))
    compiles = {o: r for o, r in recs.items() if pat.match(o)}
    # Bazel plans a .pic.o and a .o compile of a source where either may be needed, and runs one.
    planned = {nopic(o) for o in aq if pat.match(o)}
    bad = []
    own = none = direct = direct_bad = 0
    foreign, named, dmismatch, nodecoy, unfound, elsewhere, noparams, sealed = {}, {}, [], [], [], [], [], []
    gen = re.compile(r"^bazel-out/[^/]+/bin/external/%s[+~]/" % re.escape(mod))
    sample = None
    for o in sorted(compiles):
        reads = sorted({p for p in compiles[o] if p.rsplit("/", 1)[-1] in TRACKED})
        cfg = [p for p in reads if p.rsplit("/", 1)[-1] == "config.h"]
        src, args, params, owner = aq.get(o, (None, [], None, (None, None)))
        sl = search_list(args)
        roots = {posixnorm(d) for _, d in sl}
        for p in reads:
            if module_of(p) == mod:
                own += 1
            elif bare(p, roots):
                foreign[p] = foreign.get(p, 0) + 1
            else:
                # Another module's header under a folder of its own, as xz's <lzma/version.h>:
                # no bare #include "version.h" reaches it.
                named[p] = named.get(p, 0) + 1
        if not cfg:
            none += 1
        if len(cfg) > 1:
            bad.append("%s read %d config.h files: %s" % (o, len(cfg), ", ".join(cfg)))
        if o not in aq:
            bad.append("%s: no compile action for it in the query" % o)
        elif params and params[1] is None:
            # Its command line is in a params file that is not on disk: source and search list
            # unknown, so nothing of this compile is checked.
            noparams.append(params[0])
        elif src is None:
            bad.append("%s: its command line%s names no source" % (o, " (read from %s)" % params[0] if params else ""))
        elif re.match(r"^external/%s[+~]/" % re.escape(mod), src) or gen.match(src):
            # A source of the module's tree is read from the copy the row overrides it with; one
            # the build generated (a copy, say) from the execution root.
            f = (os.path.join(tree, src.split("/", 2)[2]) if src.startswith("external/")
                 else os.path.join(root, src) if root else "")
            if not f or not os.path.isfile(f):
                # Not found: this source would go unchecked.
                unfound.append(src)
            elif DIRECT.search(open(f, encoding="utf-8", errors="replace").read()):
                direct += 1
                if len(cfg) != 1 or module_of(cfg[0]) != mod:
                    direct_bad += 1
                    bad.append("%s includes config.h but read %s" % (src, ", ".join(cfg) or "none"))
        else:
            # A source from another repository: its text is not looked at.
            elsewhere.append(src)
        if execroot:
            dfile = re.sub(r"\.(o|obj)$", ".d", os.path.join(execroot, o))
            if os.path.isfile(dfile):
                txt = open(dfile, encoding="utf-8", errors="replace").read().replace("\\\n", " ")
                dep = txt.split(":", 1)[1].split() if ":" in txt else []
                dreads = sorted({posixnorm(os.path.relpath(p, execroot) if os.path.isabs(p) else p)
                                 for p in dep if p.rsplit("/", 1)[-1] in TRACKED})
                if dreads != reads:
                    dmismatch.append("%s: .d %s, Bazel's record %s" % (o, dreads, reads))
            else:
                dmismatch.append("%s: no .d file" % o)
        if decoy and not any(re.search(r"(^|/)external/cfg_decoy[+~]$", d) for _, d in sl):
            if (owner[1] and owner[1] not in PLANTED_RULES and sl
                    and all(module_of(posixnorm(d)) == mod for _, d in sl)):
                # A compile of a rule the decoys are not planted in, that sees only its own
                # module's folders: no other module's header, decoy or real, can reach it.
                sealed.append("%s (%s, %s)" % (src or o, owner[0], owner[1]))
            else:
                nodecoy.append(src or o)
        if sample is None and src and src.rsplit("/", 1)[-1] in SAMPLES:
            sample = (src, sl)
    if not compiles:
        bad.append("Bazel's action cache holds no compile of %s" % mod)
    if noparams:
        bad.append("%d compiles' command lines are in params files not found in the execution root, so their sources and search lists are unknown: %s"
                   % (len(noparams), ", ".join(noparams[:5])))
    if unfound:
        bad.append("%d compiled sources not found in the module's tree or the execution root, so not checked: %s" % (len(unfound), ", ".join(unfound[:5])))
    # The floor: a module whose compiles show no source that includes config.h has had nothing
    # verified, whatever else holds. On Windows, with no .d files to compare, this and the check
    # above are what keep an empty or unreadable record from passing.
    if compiles and not direct:
        bad.append("no compiled source of %s was found to include config.h, so no read of it was verified" % mod)
    missing = sorted(planned - {nopic(o) for o in compiles})
    if missing:
        bad.append("%d sources in the query were compiled in no form Bazel recorded: %s" % (len(missing), ", ".join(missing[:5])))
    if foreign:
        bad.append("%d reads of another module's header: %s" % (sum(foreign.values()), "; ".join("%s x%d" % kv for kv in sorted(foreign.items()))))
    if dmismatch:
        bad.append("%d compiles where the .d file and Bazel's record differ: %s" % (len(dmismatch), "; ".join(dmismatch[:3])))
    if nodecoy:
        bad.append("%d compiles without the decoys' root on their search path: %s" % (len(nodecoy), ", ".join(nodecoy[:5])))
    lines = ["%s: %d compiles; %d reads of its own config.h, config_vars.h or version.h, "
             "%d of another module's that a bare #include could reach; %d read no config.h; "
             "%d sources include config.h directly, %d of them read exactly one, their own"
             % (mod, len(compiles), own, sum(foreign.values()), none, direct, direct - direct_bad)]
    if elsewhere:
        lines.append("%s: %d compiles of another repository's sources, not looked at: %s"
                     % (mod, len(elsewhere), ", ".join(sorted(set(elsewhere))[:5])))
    if named:
        lines.append("%s: also read, under folders of their own (not reachable by a bare #include): %s"
                     % (mod, "; ".join("%s x%d" % kv for kv in sorted(named.items()))))
    if execroot:
        lines.append("%s: the .d file matches Bazel's record for %d of %d compiles" % (mod, len(compiles) - len(dmismatch), len(compiles)))
    if decoy:
        lines.append("%s: the decoys' repository root is on the search path of %d of %d compiles"
                     % (mod, len(compiles) - len(nodecoy) - len(sealed), len(compiles)))
        if sealed:
            lines.append("%s: %d compiles of a rule the decoys are not planted in (not a %s), with only %s's own folders "
                         "on their search lists, so no other module's header can reach them: %s"
                         % (mod, len(sealed), ", ".join(PLANTED_RULES), mod, "; ".join(sealed[:5])))
    if sample:
        lines.append(search_line(mod, *sample))
    lines += ["FAIL %s: %s" % (mod, b) for b in bad]
    return not bad, lines


def undeclared(text):
    """{(module, source): [header]} from Bazel's undeclared-inclusion errors.

    The error names the rule ('@@htslib+//:objects') on its first line, then the source relative
    to the rule's package, then each header that the compile read and the rule does not declare."""
    out, key, mod = {}, None, None
    for line in text.splitlines():
        m = re.search(r"undeclared inclusion\(s\) in rule '@@?([A-Za-z0-9_.-]+?)[+~]?//", line)
        if m:
            mod, key = m.group(1), None
            continue
        m = re.search(r"included by '([^']+)'", line)
        if m:
            key = (mod, posix(m.group(1)))
            out.setdefault(key, [])
            continue
        m = re.match(r"^\s+'([^']+)'\s*$", line)
        if m and key:
            out[key].append(posix(m.group(1)))
            continue
        key = None
    return out


# ---------------------------------------------------------------------------------------------
# row

def cmd_row(argv):
    import argparse
    ap = argparse.ArgumentParser(prog="probe.py row")
    ap.add_argument("name")
    ap.add_argument("--trees", required=True, help="module=variant,...")
    ap.add_argument("--decoy", action="store_true")
    ap.add_argument("--first", default="@htscodecs//...")
    ap.add_argument("--build", required=True)
    ap.add_argument("--check", required=True, help="modules whose compiles are checked")
    ap.add_argument("--control", action="store_true",
                    help="expect the build to fail with htslib's compiles reading another module's config.h")
    ap.add_argument("--test", default="")
    ap.add_argument("--tests", type=int, default=0)
    ap.add_argument("--recheck", action="store_true", help="check a row already run, from its saved files")
    a = ap.parse_args(argv)
    t = os.path.join(WORK, "t")
    overrides = {}
    for kv in a.trees.split(","):
        m, v = kv.split("=")
        overrides[m] = os.path.join(t, v)
    d = os.path.join(WORK, "r", a.name)
    fl = flags("PROBE_FLAGS")
    if a.recheck:
        st = json.load(open(os.path.join(d, "state.json")))
        rc1, rc, rcq, execroot = st["rc1"], st["rc"], st["rcq"], st["execroot"]
        text = open(os.path.join(d, "build.log"), encoding="utf-8").read()
        ac = open(os.path.join(d, "action_cache.txt"), encoding="utf-8").read()
    else:
        shutil.rmtree(d, ignore_errors=True)
        write_consumer(d, overrides, a.decoy)
    # A define of this row's own on the modules' compiles, so none is served from a cache and
    # each runs, and is recorded, here. One flag per module: an alternation's | would reach
    # cmd.exe unquoted on Windows, where bazelisk is a batch file.
    tok = "-DCFG_PROBE_%s_%d" % (re.sub(r"\W", "_", a.name), int(time.time()))
    for m in overrides:
        rx = "external/%s[+~]/.*@%s" % (re.escape(m), tok)
        fl += ["--per_file_copt=" + rx, "--host_per_file_copt=" + rx]
    fl += ["--disk_cache=" + posix(os.path.join(WORK, "dc")), "--remote_download_outputs=all"]
    log("== row %s: %s%s; Bazel %s" % (a.name, a.trees, ", decoys planted" if a.decoy else "", os.environ.get("USE_BAZEL_VERSION", "?")))
    for f in ("MODULE.bazel", ".bazelrc", "BUILD.bazel"):
        log("--- %s\n%s" % (f, open(os.path.join(d, f), encoding="utf-8").read()))
    if not a.recheck:
        rc1, _ = bazel(a.name, d, ["build", "--keep_going"] + fl + ["--"] + a.first.split(), os.path.join(d, "build1.log"))
        rc, text = bazel(a.name, d, ["build", "--keep_going"] + fl + ["--"] + a.build.split(), os.path.join(d, "build.log"))
        _, ac = bazel(a.name, d, ["dump", "--action_cache"], os.path.join(d, "action_cache.txt"), show=False, split=True)
        query = " + ".join("deps(%s)" % x for x in (a.first + " " + a.build).split())
        rcq, _ = bazel(a.name, d, ["aquery", "--output=jsonproto", "--include_param_files"] + fl + ["mnemonic('CppCompile', %s)" % query],
                       os.path.join(d, "aquery.json"), show=False, split=True)
        # The links into virtual include folders, for the folders named by a hash.
        rcl, _ = bazel(a.name, d, ["aquery", "--output=jsonproto"] + fl + ["mnemonic('Symlink', %s)" % query],
                       os.path.join(d, "aquery-links.json"), show=False, split=True)
        _, er = bazel(a.name, d, ["info"] + fl + ["execution_root"], os.path.join(d, "info.log"), show=False, split=True)
        execroot = er.strip().splitlines()[-1].strip() if er.strip() else ""
        json.dump({"rc1": rc1, "rc": rc, "rcq": rcq, "rcl": rcl, "execroot": execroot}, open(os.path.join(d, "state.json"), "w"))
    else:
        rcl = st.get("rcl")
    errs = sorted({l for l in text.splitlines() if l.startswith("ERROR: ") and "Build did NOT" not in l})
    log("first build (%s): exit %d; build (%s): exit %d, %d ERROR lines" % (a.first, rc1, a.build, rc, len(errs)))
    for l in errs[:15]:
        log("  " + l)
    recs = parse_action_cache(ac)
    HASHED.clear()
    links = os.path.join(d, "aquery-links.json")
    hlines = []
    if rcl == 0 and os.path.isfile(links):
        got, hlines = parse_links(links)
        HASHED.update(got)
    aq = parse_aquery(os.path.join(d, "aquery.json"), execroot) if rcq == 0 else {}
    show_query(d, aq, execroot)
    # Folders named by a hash on the compiles' search lists, and whose module each is.
    seen = sorted({m.group(1) for v in aq.values() for _, f in search_list(v[1]) for m in [HASHED_DIR.search(f)] if m})
    if seen:
        shown = "%d (%s), %d of them given to a module" % (len(seen), ", ".join(seen), sum(1 for h in seen if h in HASHED))
    else:
        shown = "none"
    hline = ("include folders named by a hash on the compiles' search lists: %s; the query of links into such folders (exit %s): %s"
             % (shown, rcl, "; ".join(hlines) or "none"))
    log(hline)
    # A compile's .d file sits beside its object: GCC and clang write one, cl.exe does not.
    has_d = bool(execroot) and any(os.path.isfile(os.path.join(execroot, re.sub(r"\.(o|obj)$", ".d", o)))
                                   for o in recs if re.search(r"/_objs/.+\.(o|obj)$", o))
    log("Bazel's action cache: %d records; compile query: %d actions (exit %d); .d files: %s"
        % (len(recs), len(aq), rcq, "yes" if has_d else "none (cl.exe writes none)"))
    compilers = sorted({os.path.basename(v[1][0]) for v in aq.values() if v[1]})
    log("compilers: %s" % ", ".join(compilers))
    pline = params_line(aq, recs)
    log(pline)
    ok = True
    out = ["### Row %s, Bazel %s" % (a.name, os.environ.get("USE_BAZEL_VERSION", "?")),
           "- Trees: %s%s" % (a.trees, "; decoys planted first in deps" if a.decoy else ""),
           "- Build: %s first (exit %d), then %s (exit %d); compilers: %s" % (a.first, rc1, a.build, rc, ", ".join(compilers)),
           "- " + pline,
           "- " + hline]
    if a.control:
        und = undeclared(text)
        hit = {k: hs for k, hs in und.items() if k[0] == "htslib" and any(h.endswith("config.h") and module_of(h) not in (None, "htslib") for h in hs)}
        hpat = re.compile(r"^bazel-out/[^/]+/bin/external/htslib[+~]/(?:.*/)?_objs/.+\.(o|obj)$")
        ran = {o: r for o, r in recs.items() if hpat.match(o)}
        own = sum(1 for r in ran.values() if any(p.endswith("config.h") and module_of(p) == "htslib" for p in r))
        oth = sum(1 for r in ran.values() if any(p.endswith("config.h") and module_of(p) != "htslib" for p in r))
        heads = sorted({h for hs in hit.values() for h in hs if h.endswith("config.h")})
        out.append("- htslib compiles that failed on reading another module's config.h: %d (%s); compiles that ran: %d, %d read htslib's own, %d another's"
                   % (len(hit), ", ".join(heads), len(ran), own, oth))
        reproduced = rc != 0 and (len(hit) + oth) > 0
        # The search list of one htslib compile, from the compile query (a compile that failed
        # has no record in the action cache, but the query plans it).
        sample = next(((src, search_list(args)) for o, (src, args, _, _) in sorted(aq.items())
                       if hpat.match(o) and src and src.rsplit("/", 1)[-1] in SAMPLES), None)
        lost = sorted(pf[0] for o, (_, _, pf, _) in aq.items()
                      if hpat.match(o) and pf and pf[1] is None and re.search(r"/hts(\.pic)?\.(o|obj)$", o))
        out.append("- " + (search_line("htslib", *sample) if sample else
                           "htslib: no compile of hts.c in the query with a readable command line, so no search list"
                           + ("; its params files are not in the execution root: %s" % ", ".join(lost) if lost else "")))
        out.append("- Control: %s" % ("the failure reproduced: own header only loses here" if reproduced
                                       else "NOT reproduced: own header only held, or failed otherwise"))
        ok = ok and reproduced
    else:
        if rc1 or rc:
            ok = False
            out.append("- FAIL: the build failed")
            out += ["  - " + l for l in errs[:10]]
        if not has_d and os.name != "nt":
            ok = False
            out.append("- FAIL: no .d files beside the compiles, so no record could be checked against one")
        for m in a.check.split(","):
            good, lines = check_module(m, overrides[m], recs, aq, execroot if has_d else "", a.decoy, execroot)
            ok = ok and good
            out += ["- " + l for l in lines]
        if a.test and ok and not a.recheck:
            rct, tt = bazel(a.name, d, ["test", "--keep_going", "--test_output=errors", "--nocache_test_results"] + fl + flags("PROBE_TEST_FLAGS") + ["--"] + a.test.split(),
                            os.path.join(d, "test.log"))
            last = ([l for l in tt.splitlines() if re.match(r"^Executed .* tests?", l)] or ["no test summary"])[-1]
            want = ("Executed 1 out of 1 test: 1 test passes." if a.tests == 1 else
                    "Executed %d out of %d tests: %d tests pass." % (a.tests, a.tests, a.tests))
            out.append("- Tests (%s): exit %d; %s" % (a.test, rct, last))
            if last != want:
                ok = False
                out.append("- FAIL: expected \"%s\"" % want)
    if not a.recheck:
        bazel(a.name, d, ["shutdown"], os.path.join(d, "shutdown.log"), show=False)
    out.append("- Row %s: %s" % (a.name, "PASS" if ok else "FAIL"))
    log("\n".join(out))
    summary(out + [""])
    if not ok:
        log("::error::row %s failed" % a.name)
    return 0 if ok else 1


def main():
    if not WORK:
        sys.exit("PROBE_WORK is not set")
    if len(sys.argv) > 2 and sys.argv[1] == "trees":
        cmd_trees(sys.argv[2:])
        return 0
    if len(sys.argv) > 2 and sys.argv[1] == "row":
        return cmd_row(sys.argv[2:])
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(main())
