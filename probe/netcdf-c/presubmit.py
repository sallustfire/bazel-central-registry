"""presubmit.py PRESUBMIT_YML OUTDIR: lay out the entry's presubmit tasks for the probe's shell steps.

The HDF5 probe's (ci-probe/hdf5-2.3.0-r9), with one addition: each task's folder also gets a file
"bazel", its bazel field with a ${{ name }} read from its matrix, one release or track a line, and
covers.sh says whether that list covers a row's release. Otherwise unchanged, bar this paragraph.

Reads the registry entry's presubmit.yml (PyYAML, from the registry's own hashed lock) and writes,
for each task, a folder OUTDIR/<n>-<kind>-<task name> holding plain files, one item a line:
module_path (empty for a top-level task), build_flags, build_targets, test_flags, test_targets,
platforms: the task's platform field with a ${{ name }} read from its matrix, so a task the presubmit
keeps to the unix platforms says so, and bazel, read the same way.
kind is "top" for a task under tasks:, "module" for one under bcr_test_module.tasks. Also writes
OUTDIR/tasks.txt, one folder name a line, and prints each task.

The probe runs every task on every row: the rows are its own matrix (the goal's systems and Bazel
versions), not the presubmit's, so a task's platform and bazel fields are printed, not applied,
bar one rule the workflow reads from platforms: a task whose platforms leave out "windows" is
skipped on the Windows rows, as presubmit would never run it there.
Exit 0 when at least one task has targets, 1 when none has, 2 when the file can't be read or has
an unknown shape (a task that is not a mapping, a target list that is not a list of strings).
"""
import os
import re
import sys

import yaml

LISTS = ("build_flags", "build_targets", "test_flags", "test_targets")
MATRIX_REF = re.compile(r"^\$\{\{\s*([A-Za-z_][A-Za-z0-9_]*)\s*\}\}$")


def platforms(task, matrix, key="platform"):
    """The task's platforms (or, with key "bazel", its Bazel releases and tracks), one string each:
    a ${{ name }} is read from the matrix."""
    v = task.get(key)
    out = []
    for item in v if isinstance(v, list) else [v]:
        if item is None:
            continue
        m = MATRIX_REF.match(str(item).strip())
        values = (matrix or {}).get(m.group(1)) if m else None
        if m and isinstance(values, list):
            out.extend(str(x) for x in values)
        else:
            out.append(str(item))
    return out


def strings(task, key, where):
    v = task.get(key) or []
    if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
        raise ValueError("%s: %s is not a list of strings" % (where, key))
    return v


def main(argv):
    if len(argv) != 2:
        print("usage: presubmit.py PRESUBMIT_YML OUTDIR")
        return 2
    try:
        with open(argv[0], encoding="utf-8") as f:
            doc = yaml.safe_load(f)
        tasks = []
        for name, task in ((doc or {}).get("tasks") or {}).items():
            tasks.append(("top", name, task, "", (doc or {}).get("matrix")))
        mod = (doc or {}).get("bcr_test_module")
        if mod:
            for name, task in (mod.get("tasks") or {}).items():
                tasks.append(("module", name, task, str(mod.get("module_path", "")), mod.get("matrix")))
        for kind, name, task, _, _ in tasks:
            if not isinstance(task, dict):
                raise ValueError("task %s is not a mapping" % name)
            for k in LISTS:
                strings(task, k, name)
    except (OSError, yaml.YAMLError, ValueError, AttributeError) as e:
        print("presubmit: ERROR, %s" % e)
        return 2
    os.makedirs(argv[1], exist_ok=True)
    names, useful = [], 0
    for n, (kind, name, task, path, matrix) in enumerate(tasks):
        folder = "%d-%s-%s" % (n, kind, re.sub(r"[^A-Za-z0-9_.-]", "_", name))
        d = os.path.join(argv[1], folder)
        os.makedirs(d)
        with open(os.path.join(d, "module_path"), "w", encoding="utf-8", newline="\n") as f:
            f.write(path + "\n" if path else "")
        for k in LISTS:
            with open(os.path.join(d, k), "w", encoding="utf-8", newline="\n") as f:
                f.writelines(x + "\n" for x in strings(task, k, name))
        with open(os.path.join(d, "platforms"), "w", encoding="utf-8", newline="\n") as f:
            f.writelines(x + "\n" for x in platforms(task, matrix))
        with open(os.path.join(d, "bazel"), "w", encoding="utf-8", newline="\n") as f:
            f.writelines(x + "\n" for x in platforms(task, matrix, "bazel"))
        names.append(folder)
        useful += bool(task.get("build_targets") or task.get("test_targets"))
        print("%s: %s task %r (name %r), module_path %r, platform %r (%s), bazel %r (%s)" % (
            folder, kind, name, task.get("name"), path, task.get("platform"),
            " ".join(platforms(task, matrix)) or "none", task.get("bazel"),
            " ".join(platforms(task, matrix, "bazel")) or "none"))
        for k in LISTS:
            print("  %s: %s" % (k, " ".join(strings(task, k, name)) or "(none)"))
    with open(os.path.join(argv[1], "tasks.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.writelines(x + "\n" for x in names)
    if not useful:
        print("presubmit: FAIL, no task with targets")
        return 1
    print("presubmit: %d task(s), %d with targets" % (len(names), useful))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
