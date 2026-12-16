#!/usr/bin/env python3
"""presubmit.py PRESUBMIT_YML COMMAND ...: read a registry presubmit.yml for the abscab-cpp probe.

The runners have no YAML library in common, so this reads the part of YAML that registry
presubmit files use: mappings nested by indentation, lists of scalars ("- x" lines or [a, b]),
quoted and plain scalars, comments and a leading "---". It refuses anything else (anchors,
aliases, merge keys, block scalars, lists of mappings) rather than guess.

Commands:
  tasks ROW BAZEL        the tasks that the registry would run on a probe row, one a line, as
                         GROUP/TASK. GROUP is "tasks" (run in the anonymous consumer) or
                         "bcr_test_module" (run in its module_path). ROW is one of windows, mingw,
                         macos_arm64, macos, linux_x86_64, linux_arm64; BAZEL is the row's exact
                         Bazel version. A task applies when one of its platforms stands for ROW and
                         one of its Bazel versions matches BAZEL (see bazel_matches).
  get GROUP/TASK KEY     the values of KEY (build_targets, test_targets, build_flags, test_flags),
                         one a line; nothing when the task has no such key
  env GROUP/TASK         the task's environment, NAME=VALUE a line
  module_path            bcr_test_module's module_path

Exit 0 with the answer; 2 when the file can't be read or holds something refused. Never 1, so a
misread file can't pass for a fault of the module.
"""
import re
import sys

TASK_KEYS = {"name", "platform", "bazel", "build_targets", "test_targets", "build_flags",
             "test_flags", "environment"}
LIST_KEYS = ("build_targets", "test_targets", "build_flags", "test_flags")
ROWS = ("windows", "mingw", "macos_arm64", "macos", "linux_x86_64", "linux_arm64")
MATRIX_REF = re.compile(r"^\$\{\{\s*([A-Za-z0-9_]+)\s*\}\}$")


class Refused(Exception):
    pass


def scalar(text):
    text = text.strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in "'\"":
        return text[1:-1]
    if text.startswith("[") and text.endswith("]"):
        inner = text[1:-1].strip()
        return [scalar(x) for x in inner.split(",")] if inner else []
    if text[:1] in ("{", "&", "*", "|", ">", "!"):
        raise Refused("a value this reader doesn't take: %r" % text)
    return text


def strip_comment(line):
    out, quote = [], None
    for i, c in enumerate(line):
        if quote:
            if c == quote:
                quote = None
        elif c in "'\"":
            quote = c
        elif c == "#" and (i == 0 or line[i - 1] in " \t"):
            break
        out.append(c)
    return "".join(out).rstrip()


def parse(text):
    lines = []
    for raw in text.splitlines():
        if "\t" in raw[: len(raw) - len(raw.lstrip())]:
            raise Refused("a tab in the indentation: %r" % raw)
        line = strip_comment(raw)
        if line.strip() == "---" and not lines:
            continue
        if line.strip():
            lines.append((len(line) - len(line.lstrip()), line.strip()))
    pos = 0

    def block(indent):
        nonlocal pos
        if pos >= len(lines):
            raise Refused("a key with no value at the end")
        ind, first = lines[pos]
        if ind < indent:
            raise Refused("bad indentation at %r" % first)
        if first == "-" or first.startswith("- "):
            out = []
            while pos < len(lines) and lines[pos][0] == ind and lines[pos][1].startswith("-"):
                item = lines[pos][1][1:].strip()
                if not item or re.match(r"^[A-Za-z0-9_]+:( |$)", item):
                    raise Refused("a list of mappings at %r" % lines[pos][1])
                out.append(scalar(item))
                pos += 1
            return out
        out = {}
        while pos < len(lines) and lines[pos][0] == ind:
            m = re.match(r"^([A-Za-z0-9_.-]+):(?: (.*))?$", lines[pos][1])
            if not m:
                raise Refused("not a key at %r" % lines[pos][1])
            key, rest = m.group(1), (m.group(2) or "").strip()
            pos += 1
            if key in out or key == "<<":
                raise Refused("key %s twice, or a merge key" % key)
            if rest:
                out[key] = scalar(rest)
            elif pos < len(lines) and (lines[pos][0] > ind or
                                       (lines[pos][0] == ind and lines[pos][1].startswith("-"))):
                out[key] = block(ind)
            else:
                raise Refused("key %s has no value" % key)
        if pos < len(lines) and lines[pos][0] > ind:
            raise Refused("bad indentation at %r" % lines[pos][1])
        return out

    doc = block(0)
    if pos != len(lines):
        raise Refused("text after the document at %r" % lines[pos][1])
    return doc


def rows_of(platform):
    """The probe rows that a registry platform name stands for."""
    p = str(platform)
    if p.startswith("windows"):
        return {"windows", "mingw"}
    if p == "macos_arm64":
        return {"macos_arm64"}
    if p.startswith("macos"):
        return {"macos"}
    if p.endswith("_arm64"):
        return {"linux_arm64"}
    if re.match(r"^(debian|ubuntu|rockylinux|fedora|centos|almalinux)", p):
        return {"linux_x86_64"}
    raise Refused("unknown platform %r" % p)


def bazel_matches(entry, bazel):
    """Whether a presubmit Bazel entry selects the row's exact Bazel version.

    "N.x" and "N.*" stand for the newest release of major N; the probe's row of that major is taken
    to be it, release candidates too for "N.*". A literal version matches only itself. "rolling",
    "last_green" and "last_rc" never match a numbered row."""
    e, b = str(entry).strip(), str(bazel).strip()
    m = re.match(r"^(\d+)\.(x|\*)$", e)
    if m:
        major = re.match(r"^(\d+)\.", b)
        if not major or major.group(1) != m.group(1):
            return False
        return m.group(2) == "*" or re.match(r"^\d+\.\d+\.\d+$", b) is not None
    return e == b


def expand(value, matrix, what):
    """A task's platform or bazel value as a list: a ${{ name }} reference reads the matrix."""
    if isinstance(value, list):
        return value
    m = MATRIX_REF.match(str(value))
    if not m:
        return [value]
    if not isinstance(matrix, dict) or m.group(1) not in matrix:
        raise Refused("%s %s names no matrix entry" % (what, value))
    got = matrix[m.group(1)]
    return got if isinstance(got, list) else [got]


def all_tasks(doc):
    if not isinstance(doc, dict):
        raise Refused("the file is not a mapping")
    other = sorted(set(doc) - {"matrix", "tasks", "bcr_test_module"})
    if other:
        raise Refused("top-level keys %s" % other)
    found = []
    for group, holder in (("tasks", doc), ("bcr_test_module", doc.get("bcr_test_module"))):
        if holder is None:
            continue
        if group == "bcr_test_module":
            if not isinstance(holder, dict) or not isinstance(holder.get("module_path"), str):
                raise Refused("bcr_test_module has no module_path")
            extra = sorted(set(holder) - {"module_path", "matrix", "tasks"})
            if extra:
                raise Refused("bcr_test_module keys %s" % extra)
        tasks = holder.get("tasks")
        if tasks is None and group == "tasks":
            continue
        if not isinstance(tasks, dict) or not tasks:
            raise Refused("%s has no tasks" % group)
        for name, t in tasks.items():
            if not isinstance(t, dict):
                raise Refused("task %s/%s is not a mapping" % (group, name))
            extra = sorted(set(t) - TASK_KEYS)
            if extra:
                raise Refused("task %s/%s sets %s, which the probe doesn't run" % (group, name, extra))
            for k in LIST_KEYS:
                if k in t and not (isinstance(t[k], list) and all(isinstance(x, str) for x in t[k])):
                    raise Refused("task %s/%s: %s is not a list of strings" % (group, name, k))
            if "environment" in t and not (isinstance(t["environment"], dict) and
                                           all(isinstance(v, str) for v in t["environment"].values())):
                raise Refused("task %s/%s: environment is not a mapping of strings" % (group, name))
            if "platform" not in t or "bazel" not in t:
                raise Refused("task %s/%s has no platform or no bazel" % (group, name))
            found.append(("%s/%s" % (group, name), t, holder.get("matrix")))
    if not found:
        raise Refused("no tasks")
    return found


def main(argv):
    if len(argv) < 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        return 2
    path, cmd, rest = argv[0], argv[1], argv[2:]
    try:
        doc = parse(open(path, encoding="utf-8").read())
        tasks = all_tasks(doc)
        byname = {n: t for n, t, _ in tasks}
        if cmd == "tasks" and len(rest) == 2 and rest[0] in ROWS:
            row, bazel = rest
            for name, t, matrix in tasks:
                plats = expand(t["platform"], matrix, "platform")
                bazels = expand(t["bazel"], matrix, "bazel")
                if any(row in rows_of(p) for p in plats) and any(bazel_matches(b, bazel) for b in bazels):
                    print(name)
            return 0
        if cmd == "get" and len(rest) == 2 and rest[1] in LIST_KEYS:
            t = byname.get(rest[0])
            if t is None:
                raise Refused("no task %s" % rest[0])
            for x in t.get(rest[1], []):
                if "${{" in x:
                    raise Refused("%s of %s uses %r" % (rest[1], rest[0], x))
                print(x)
            return 0
        if cmd == "env" and len(rest) == 1:
            t = byname.get(rest[0])
            if t is None:
                raise Refused("no task %s" % rest[0])
            for k, v in t.get("environment", {}).items():
                print("%s=%s" % (k, v))
            return 0
        if cmd == "module_path" and not rest:
            if "bcr_test_module" not in doc:
                raise Refused("no bcr_test_module")
            print(doc["bcr_test_module"]["module_path"])
            return 0
        print("presubmit: unknown command %r" % " ".join(argv[1:]), file=sys.stderr)
        return 2
    except (OSError, UnicodeDecodeError) as e:
        print("presubmit: CAN'T READ %s: %s" % (path, e), file=sys.stderr)
        return 2
    except Refused as e:
        print("presubmit: CAN'T READ %s: %s" % (path, e), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
