"""presubmit.py PRESUBMIT_YML OUTDIR --platform P --bazel B [--any-bazel] [--also-track N] [--gnu-flags] [--msvc-flags] [--force-task NAME]...

Lays out the presubmit tasks of one registry entry that a probe row runs, as plain files for the
workflow's shell steps.

Reads presubmit.yml as the registry's CI does: a task's fields may name a matrix entry with
${{ name }}, from the top-level matrix for a task under tasks:, from bcr_test_module's matrix for one
of its tasks. platform and bazel are the row's own; every other matrix entry a task names (libzip's
build_flags, a list of flag lists) is expanded, one variant per value, as the registry's CI runs one
job per value. A field that names the same entry twice (libzip's build_flags and test_flags) takes
the same value in each variant.

A task runs on the row when its platform list names P, and its bazel list covers B: an entry equal
to B, or a track "N.x" or "N.*" with B's major N; "rolling" covers only B = "rolling".
--any-bazel drops the bazel test, for the MinGW rows: the registry's CI builds Windows with MSVC
only, so no presubmit names a MinGW row's Bazel; those rows run the tasks that name windows, on
Bazel releases the probe picks.

--also-track N: B is also covered by a track "N.x" or "N.*", for a release candidate of the next
major (10.0.0rc4 with N = 9), which no presubmit names yet: the row runs the tasks of the newest
track the presubmit names, and only those, where --any-bazel would also run the older tracks' tasks.

--force-task NAME (repeatable): the task NAME (under tasks: or bcr_test_module) runs whatever its
platform list says, if its bazel list covers the row. For a test module task that the presubmit runs
on Linux only, to see whether it passes elsewhere before its platform list is widened. Such a task's
listing says "forced".

--gnu-flags rewrites a flag written for Microsoft's compiler driver into the GNU driver's spelling,
for the MinGW rows: --cxxopt=/std:c++17 (and --host_cxxopt=) becomes --cxxopt=-std=c++17, the
spelling the same presubmit gives its Linux tasks. Any other flag whose value starts with "/" is an
error: the probe has no rule for it.

--msvc-flags rewrites the GNU spelling of the C++17 flag (-std=c++17 or --std=c++17, after
--cxxopt= or --host_cxxopt=) into Microsoft's /std:c++17, for a forced task written for Linux that
runs on a Microsoft compiler row. Other flags pass unchanged.

For each variant that runs it writes OUTDIR/<n>-<top|module>-<task name>[-<k>]/ with module_path
(empty for a top-level task), build_flags, build_targets, test_flags, test_targets (one item a
line) and note (the variant's matrix values and any rewritten flag), and lists the folders in
OUTDIR/tasks.txt. Every task, run or not, is printed with its reason.

Exit 0 when at least one variant runs, 1 when none does, 2 when the file can't be read, has a shape
this doesn't know, or has a flag --gnu-flags can't rewrite.
"""
import argparse
import itertools
import os
import re
import sys

import yaml

LISTS = ("build_flags", "build_targets", "test_flags", "test_targets")
REF = re.compile(r"^\$\{\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\}$")
MSVC_STD = {"/std:c++17": "-std=c++17"}
GNU_STD = {"-std=c++17": "/std:c++17", "--std=c++17": "/std:c++17"}
FLAG_OPTS = ("--cxxopt=", "--host_cxxopt=", "--copt=", "--host_copt=", "--conlyopt=",
             "--host_conlyopt=", "--linkopt=", "--host_linkopt=")


class Bad(Exception):
    pass


def ref(value):
    m = REF.match(str(value).strip()) if isinstance(value, str) else None
    return m.group(1) if m else None


def listed(task, key, matrix):
    """A platform or bazel field as a list of strings, matrix references read."""
    v = task.get(key)
    out = []
    for item in v if isinstance(v, list) else [v]:
        if item is None:
            continue
        name = ref(item)
        if name is not None:
            values = (matrix or {}).get(name)
            if not isinstance(values, list):
                raise Bad("%s names matrix entry %r, which is not a list" % (key, name))
            out.extend(str(x) for x in values)
        else:
            out.append(str(item))
    return out


def covers(entries, bazel, also_track=None):
    majors = {bazel.split(".")[0]}
    if also_track:
        majors.add(also_track)
    for e in entries:
        if e == bazel:
            return True
        if bazel != "rolling" and (e.endswith(".x") or e.endswith(".*")) and e.split(".")[0] in majors:
            return True
    return False


def variants(task, matrix, where):
    """(values, fields) for each variant: the matrix values used, and the four lists."""
    names = []
    for k in LISTS:
        n = ref(task.get(k))
        if n is not None and n not in names:
            names.append(n)
    axes = []
    for n in names:
        values = (matrix or {}).get(n)
        if not isinstance(values, list) or not values:
            raise Bad("%s: matrix entry %r is not a non-empty list" % (where, n))
        axes.append(values)
    out = []
    for combo in itertools.product(*axes) if axes else [()]:
        chosen = dict(zip(names, combo))
        fields = {}
        for k in LISTS:
            v = task.get(k)
            n = ref(v)
            if n is not None:
                v = chosen[n]
            v = v or []
            if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
                raise Bad("%s: %s is not a list of strings" % (where, k))
            fields[k] = list(v)
        out.append((chosen, fields))
    return out


def gnu(flags, where):
    out, notes = [], []
    for f in flags:
        for opt in FLAG_OPTS:
            if f.startswith(opt) and f[len(opt):].startswith("/"):
                val = f[len(opt):]
                if val not in MSVC_STD:
                    raise Bad("%s: no GNU spelling known for %s" % (where, f))
                g = opt + MSVC_STD[val]
                notes.append("%s for %s" % (g, f))
                f = g
                break
        out.append(f)
    return out, notes


def msvc(flags):
    out, notes = [], []
    for f in flags:
        for opt in ("--cxxopt=", "--host_cxxopt="):
            if f.startswith(opt) and f[len(opt):] in GNU_STD:
                g = opt + GNU_STD[f[len(opt):]]
                notes.append("%s for %s" % (g, f))
                f = g
                break
        out.append(f)
    return out, notes


def main(argv):
    p = argparse.ArgumentParser(usage=__doc__.splitlines()[0])
    p.add_argument("presubmit")
    p.add_argument("outdir")
    p.add_argument("--platform", required=True)
    p.add_argument("--bazel", required=True)
    p.add_argument("--any-bazel", action="store_true")
    p.add_argument("--also-track")
    p.add_argument("--gnu-flags", action="store_true")
    p.add_argument("--msvc-flags", action="store_true")
    p.add_argument("--force-task", action="append", default=[])
    a = p.parse_args(argv)
    try:
        with open(a.presubmit, encoding="utf-8") as f:
            doc = yaml.safe_load(f) or {}
        tasks = [("top", n, t, "", doc.get("matrix")) for n, t in (doc.get("tasks") or {}).items()]
        mod = doc.get("bcr_test_module")
        if mod:
            path = str(mod.get("module_path", "") or "")
            tasks += [("module", n, t, path, mod.get("matrix")) for n, t in (mod.get("tasks") or {}).items()]
        os.makedirs(a.outdir, exist_ok=True)
        folders = []
        for i, (kind, name, task, path, matrix) in enumerate(tasks):
            if not isinstance(task, dict):
                raise Bad("task %s is not a mapping" % name)
            plats = listed(task, "platform", matrix)
            bazels = listed(task, "bazel", matrix)
            head = "%s task %s (%r): platforms %s; bazel %s" % (
                kind, name, task.get("name"), " ".join(plats) or "none", " ".join(bazels) or "none")
            forced = name in a.force_task and a.platform not in plats
            if a.platform not in plats and not forced:
                print("%s: not run, its platforms leave out %s" % (head, a.platform))
                continue
            if not a.any_bazel and not covers(bazels, a.bazel, a.also_track):
                print("%s: not run, its bazel list leaves out %s" % (head, a.bazel))
                continue
            vs = variants(task, matrix, name)
            for k, (chosen, fields) in enumerate(vs):
                notes = ["%s=%s" % (n, " ".join(v) or "(none)") for n, v in chosen.items()]
                if forced:
                    notes.append("forced on %s" % a.platform)
                if a.gnu_flags:
                    for fk in ("build_flags", "test_flags"):
                        fields[fk], n = gnu(fields[fk], name)
                        notes += n
                if a.msvc_flags:
                    for fk in ("build_flags", "test_flags"):
                        fields[fk], n = msvc(fields[fk])
                        notes += n
                folder = "%d-%s-%s%s" % (i, kind, re.sub(r"[^A-Za-z0-9_.-]", "_", name),
                                         "-%d" % k if len(vs) > 1 else "")
                d = os.path.join(a.outdir, folder)
                os.makedirs(d)
                with open(os.path.join(d, "module_path"), "w", encoding="utf-8", newline="\n") as f:
                    f.write(path + "\n" if kind == "module" else "")
                for fk in LISTS:
                    with open(os.path.join(d, fk), "w", encoding="utf-8", newline="\n") as f:
                        f.writelines(x + "\n" for x in fields[fk])
                notes = list(dict.fromkeys(notes))
                with open(os.path.join(d, "note"), "w", encoding="utf-8", newline="\n") as f:
                    f.write("; ".join(notes) + "\n" if notes else "")
                folders.append(folder)
                print("%s: runs as %s%s" % (head, folder, " (%s)" % "; ".join(notes) if notes else ""))
                for fk in LISTS:
                    print("  %s: %s" % (fk, " ".join(fields[fk]) or "(none)"))
    except (OSError, yaml.YAMLError, Bad, AttributeError) as e:
        print("presubmit: ERROR, %s" % e)
        return 2
    with open(os.path.join(a.outdir, "tasks.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.writelines(x + "\n" for x in folders)
    if not folders:
        print("presubmit: no task runs on %s, Bazel %s" % (a.platform, a.bazel))
        return 1
    print("presubmit: %d variant(s) run on %s, Bazel %s" % (len(folders), a.platform, a.bazel))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
