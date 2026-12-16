"""config_plants.py: show that config_diff.py fails when the module's render drifts.

usage: config_plants.py REF RENDER --header NAME --build configure|cmake --kind KIND --allow JSON
                        [--sources DIR ...] [--msvc-block] [--work DIR]

Takes the same arguments as config_diff.py. First runs config_diff.py on the pair as it is, which
must pass. Then plants one fault at a time into a copy of RENDER (or, for the last plant, into a
copy of the sources) and runs config_diff.py again; each run must fail:
- undefine: a macro both sides define, and that a source reads, made "/* #undef NAME */";
- value: a macro both sides define with a whole-number value, and that a source reads, given that
  value plus one;
- define: a macro both sides leave undefined, and that a source reads, made "#define NAME 1";
- text (line-for-line headers only): a text line of the render changed;
- msvc block (--msvc-block): a line of the render's _MSC_VER block changed;
- reader: a source file that names a macro the untouched run allowed as unread, added to the
  sources, so the allowance no longer holds.
A plant with no candidate in this pair is reported as skipped; at least three must run. Exit 0
when the untouched pair passes and every plant that ran failed, 1 otherwise, 2 on a usage error.
"""
import argparse
import importlib.util
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DIFF = os.path.join(HERE, "config_diff.py")

spec = importlib.util.spec_from_file_location("config_diff", DIFF)
cd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cd)


def slots(lines):
    """name -> Slot for each slot line outside the _MSC_VER block (last one wins)."""
    blk = cd.msvc_block(lines)
    out = {}
    for i, l in enumerate(lines):
        if blk and blk[0] <= i <= blk[1]:
            continue
        s = cd.parse_line(l, i + 1)
        if s:
            out[s.name] = s
    return out


def run_diff(ref, render, a, sources):
    cmd = [sys.executable, "-I", DIFF, ref, render, "--header", a.header, "--build", a.build,
           "--kind", a.kind, "--allow", a.allow]
    if sources:
        cmd += ["--sources"] + sources
    if a.msvc_block:
        cmd.append("--msvc-block")
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    return p.returncode, p.stdout


def write(path, lines):
    with open(path, "w", encoding="utf-8", errors="surrogateescape", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ref")
    ap.add_argument("render")
    ap.add_argument("--header", required=True)
    ap.add_argument("--build", required=True, choices=["configure", "cmake"])
    ap.add_argument("--kind", required=True)
    ap.add_argument("--allow", required=True)
    ap.add_argument("--sources", nargs="*", default=[])
    ap.add_argument("--msvc-block", action="store_true")
    ap.add_argument("--work")
    a = ap.parse_args()

    rc, out = run_diff(a.ref, a.render, a, a.sources)
    if rc != 0:
        print(out.rstrip())
        print("plants: the untouched pair does not pass (exit %d), so no plant can show anything" % rc)
        return 1
    print("untouched: " + out.rstrip().splitlines()[-1])

    ref = cd.read_lines(a.ref)
    render = cd.read_lines(a.render)
    rs, ns = slots(ref), slots(render)
    src = cd.Sources(a.sources) if a.sources else None
    with open(a.allow, encoding="utf-8") as f:
        allowed_names = set()
        import json
        data = json.load(f)
        for e in data.get("slots", []) + data.get("fallbacks", []):
            allowed_names.update(e.get("names", []))

    def read(name):
        # Outside config.h every slot counts: the unread rule covers config.h only.
        if a.header != "config.h":
            return True
        return src is not None and src.reader(name) is not None

    def candidates(pred):
        for name, s in ns.items():
            if name in allowed_names or name.startswith("_") or "(" in name:
                continue
            r = rs.get(name)
            if pred(s, r) and read(name):
                yield s

    work = a.work or tempfile.mkdtemp(prefix="plants-")
    os.makedirs(work, exist_ok=True)
    plants = []

    s = next(candidates(lambda s, r: s.defined and r is not None and r.defined), None)
    if s:
        lines = list(render)
        lines[s.line - 1] = "/* #undef %s */" % s.name
        plants.append(("undefine %s" % s.name, lines, None))

    s = next(candidates(lambda s, r: s.defined and r is not None and r.defined
                        and re.fullmatch(r"-?\d+", s.value or "") and s.value == r.value), None)
    if s:
        lines = list(render)
        lines[s.line - 1] = "#define %s %d" % (s.name, int(s.value) + 1)
        plants.append(("value %s %s -> %d" % (s.name, s.value, int(s.value) + 1), lines, None))

    s = next(candidates(lambda s, r: not s.defined and (r is None or not r.defined)), None)
    if s:
        lines = list(render)
        lines[s.line - 1] = "#define %s 1" % s.name
        plants.append(("define %s" % s.name, lines, None))

    line_for_line = not (a.build == "cmake" and a.header == "config.h")
    if line_for_line:
        for i, l in enumerate(render):
            if i > 0 and l.strip() and cd.parse_line(l, i + 1) is None and not l.lstrip().startswith("#"):
                lines = list(render)
                lines[i] = l + " planted"
                plants.append(("text line %d" % (i + 1), lines, None))
                break

    if a.msvc_block:
        blk = cd.msvc_block(render)
        if blk:
            for i in range(blk[0] + 1, blk[1]):
                if render[i].strip():
                    lines = list(render)
                    lines[i] = render[i] + " planted"
                    plants.append(("msvc block line %d" % (i + 1), lines, None))
                    break

    unread = re.findall(r"^allowed (\w+): .*\(unread: ", out, re.M)
    if unread and a.sources:
        fake = os.path.join(work, "reader-src")
        os.makedirs(fake, exist_ok=True)
        with open(os.path.join(fake, "planted_reader.c"), "w") as f:
            f.write("#ifdef %s\nint planted_reader = 1;\n#endif\n" % unread[0])
        plants.append(("reader for %s" % unread[0], None, a.sources + [fake]))

    missed = 0
    for what, lines, sources in plants:
        target = a.render
        if lines is not None:
            target = os.path.join(work, "planted-" + a.header)
            write(target, lines)
        rc, pout = run_diff(a.ref, target, a, sources or a.sources)
        last = pout.rstrip().splitlines()[-1] if pout.strip() else ""
        if rc == 1:
            caught = [l for l in pout.splitlines() if l.startswith("DIFFERS")]
            print("plant %s: caught (%s)" % (what, caught[0] if caught else last))
        else:
            missed += 1
            print("plant %s: MISSED, config_diff exit %d: %s" % (what, rc, last))
    if a.work is None:
        shutil.rmtree(work, ignore_errors=True)

    head = "plants %s (%s, %s): " % (a.header, a.build, a.kind)
    if missed or len(plants) < 3:
        print(head + "FAIL, %d of %d plants missed%s" % (
            missed, len(plants), "" if len(plants) >= 3 else ", fewer than 3 plants had a candidate"))
        return 1
    print(head + "OK, all %d plants caught" % len(plants))
    return 0


if __name__ == "__main__":
    sys.exit(main())
