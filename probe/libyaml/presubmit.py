#!/usr/bin/env python3
"""presubmit.py PRESUBMIT_YML COMMAND ...: read the module's presubmit.yml for the probe.

No YAML library is on every runner, so this reads the subset that the registry's presubmit files
use: nested mappings by indentation, lists of scalars ("- x" lines or [a, b]), quoted or plain
scalars, comments, a leading "---", and anchors (&name) on a value with aliases (*name) to them. Anything else,
merge keys (<<) among it, is refused. Commands:

  tasks ROW              the tasks that apply to the probe row ROW (windows, mingw, macos_arm64,
                         macos, linux_x86_64, linux_arm64), one a line, as GROUP/TASK, where GROUP
                         is "tasks" (run in the consumer) or "bcr_test_module" (run in its
                         module_path). A task whose platform is the matrix's applies to every row; a
                         task with a literal platform applies to rows of that kind.
  get GROUP/TASK KEY     the values of KEY (build_targets, test_targets, build_flags, test_flags),
                         one a line; nothing when the task has no such key
  env GROUP/TASK         the task's environment, NAME=VALUE a line
  module_path            bcr_test_module's module_path

Keys a task may hold: name, platform, bazel, build_targets, test_targets, build_flags, test_flags,
environment. A task with any other key is refused, since the probe would not run it as the registry
does. The task's own bazel is not read: each probe row runs one fixed Bazel. Exit 0 with the
answer, 2 when the file can't be read or holds something this reader refuses (never 1, so the probe
can't take a misread file for a fault of the module).
"""
import re
import sys

TASK_KEYS = {"name", "platform", "bazel", "build_targets", "test_targets", "build_flags",
             "test_flags", "environment"}
LIST_KEYS = ("build_targets", "test_targets", "build_flags", "test_flags")
ROWS = ("windows", "mingw", "macos_arm64", "macos", "linux_x86_64", "linux_arm64")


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
        raise Refused("unsupported value %r" % text)
    return text


ANCHOR = re.compile(r"^&([A-Za-z0-9_-]+)(?:\s+(.*))?$")
ALIAS = re.compile(r"^\*([A-Za-z0-9_-]+)$")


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
    anchors = {}

    def value(rest):
        m = ALIAS.match(rest)
        if m:
            if m.group(1) not in anchors:
                raise Refused("alias *%s before its anchor" % m.group(1))
            return anchors[m.group(1)]
        return scalar(rest)

    def block(indent):
        nonlocal pos
        if pos >= len(lines):
            raise Refused("a key with no value at the end")
        if lines[pos][1].startswith("- ") or lines[pos][1] == "-":
            out = []
            ind = lines[pos][0]
            if ind < indent:
                raise Refused("bad indentation at %r" % lines[pos][1])
            while pos < len(lines) and lines[pos][0] == ind and lines[pos][1].startswith("-"):
                item = lines[pos][1][1:].strip()
                if not item or re.match(r"^[A-Za-z0-9_]+:( |$)", item):
                    raise Refused("a list of mappings at %r" % lines[pos][1])
                out.append(value(item))
                pos += 1
            return out
        out = {}
        ind = lines[pos][0]
        if ind < indent:
            raise Refused("bad indentation at %r" % lines[pos][1])
        while pos < len(lines) and lines[pos][0] == ind:
            m = re.match(r"^([A-Za-z0-9_.-]+):(?: (.*))?$", lines[pos][1])
            if not m:
                raise Refused("not a key at %r" % lines[pos][1])
            key, rest = m.group(1), (m.group(2) or "").strip()
            pos += 1
            if key in out or key == "<<":
                raise Refused("key %s twice, or a merge key" % key)
            anchor = ANCHOR.match(rest)
            if anchor:
                rest = (anchor.group(2) or "").strip()
            if rest:
                out[key] = value(rest)
            elif pos < len(lines) and (lines[pos][0] > ind or
                                       (lines[pos][0] == ind and lines[pos][1].startswith("-"))):
                out[key] = block(ind)
            else:
                raise Refused("key %s has no value" % key)
            if anchor:
                anchors[anchor.group(1)] = out[key]
        if pos < len(lines) and lines[pos][0] > ind:
            raise Refused("bad indentation at %r" % lines[pos][1])
        return out

    doc = block(0)
    if pos != len(lines):
        raise Refused("text after the document at %r" % lines[pos][1])
    return doc


def kind_of(platform):
    """The probe rows a literal registry platform name stands for."""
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


def all_tasks(doc):
    if not isinstance(doc, dict):
        raise Refused("the file is not a mapping")
    other = sorted(set(doc) - {"matrix", "tasks", "bcr_test_module"})
    if other:
        raise Refused("top-level keys %s" % other)
    found = []
    for group, holder in (("tasks", doc), ("bcr_test_module", doc.get("bcr_test_module"))):
        if group == "bcr_test_module":
            if holder is None:
                continue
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
            found.append(("%s/%s" % (group, name), t))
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
        if cmd == "tasks" and len(rest) == 1 and rest[0] in ROWS:
            for name, t in tasks:
                plat = t.get("platform", "${{ platform }}")
                if "${{" in str(plat) or rest[0] in kind_of(plat):
                    print(name)
            return 0
        if cmd == "get" and len(rest) == 2 and rest[1] in LIST_KEYS:
            t = dict(tasks).get(rest[0])
            if t is None:
                raise Refused("no task %s" % rest[0])
            for x in t.get(rest[1], []):
                if "${{" in x:
                    raise Refused("%s of %s uses %r" % (rest[1], rest[0], x))
                print(x)
            return 0
        if cmd == "env" and len(rest) == 1:
            t = dict(tasks).get(rest[0])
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
