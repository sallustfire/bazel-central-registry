"""presubmit.py PRESUBMIT_YML OUTDIR: lay out the entry's presubmit tasks for the probe's shell steps.

Reads the registry entry's presubmit.yml (PyYAML, from the registry's own hashed lock) and writes,
for each task, a folder OUTDIR/<n>-<kind>-<task name> holding plain files, one item a line:
module_path (empty for a top-level task), build_flags, build_targets, test_flags, test_targets.
kind is "top" for a task under tasks:, "module" for one under bcr_test_module.tasks. Also writes
OUTDIR/tasks.txt, one folder name a line, and prints each task.

The probe runs every task on every row: the rows are its own matrix (the goal's systems and Bazel
versions), not the presubmit's, so a task's platform and bazel fields are printed, not applied.
Exit 0 when at least one task has targets, 1 when none has, 2 when the file can't be read or has
an unknown shape (a task that is not a mapping, a target list that is not a list of strings).
"""
import os
import re
import sys

import yaml

LISTS = ("build_flags", "build_targets", "test_flags", "test_targets")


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
            tasks.append(("top", name, task, ""))
        mod = (doc or {}).get("bcr_test_module")
        if mod:
            for name, task in (mod.get("tasks") or {}).items():
                tasks.append(("module", name, task, str(mod.get("module_path", ""))))
        for kind, name, task, _ in tasks:
            if not isinstance(task, dict):
                raise ValueError("task %s is not a mapping" % name)
            for k in LISTS:
                strings(task, k, name)
    except (OSError, yaml.YAMLError, ValueError, AttributeError) as e:
        print("presubmit: ERROR, %s" % e)
        return 2
    os.makedirs(argv[1], exist_ok=True)
    names, useful = [], 0
    for n, (kind, name, task, path) in enumerate(tasks):
        folder = "%d-%s-%s" % (n, kind, re.sub(r"[^A-Za-z0-9_.-]", "_", name))
        d = os.path.join(argv[1], folder)
        os.makedirs(d)
        with open(os.path.join(d, "module_path"), "w", encoding="utf-8", newline="\n") as f:
            f.write(path + "\n" if path else "")
        for k in LISTS:
            with open(os.path.join(d, k), "w", encoding="utf-8", newline="\n") as f:
                f.writelines(x + "\n" for x in strings(task, k, name))
        names.append(folder)
        useful += bool(task.get("build_targets") or task.get("test_targets"))
        print("%s: %s task %r (name %r), module_path %r, platform %r, bazel %r" % (
            folder, kind, name, task.get("name"), path, task.get("platform"), task.get("bazel")))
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
