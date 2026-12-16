"""Give a test module its module under test as a real folder, not a link.

usage: real_path_override.py MODULE_FILE MODULE_NAME SOURCE_DIR ARCHIVE

MODULE_FILE must hold exactly one local_path_override for MODULE_NAME, and its path must name
SOURCE_DIR. This packs SOURCE_DIR into ARCHIVE (a .tar.gz, entries sorted, times and owners
zeroed) and puts in that override's place an archive_override of ARCHIVE by a file:// URL, with
its integrity. Bazel then extracts the module into its output base as real files, as it does a
module from a registry, instead of linking its repository to SOURCE_DIR.

Why: on Windows, Bazel links a local_path_override's repository to its folder with a junction.
GCC there (libcpp's find_file_in_dir, for every non-system file, to keep Windows paths short)
swaps each path it opens for the fully resolved one whenever that is shorter. Through a junction to a
folder whose path is shorter than external/<repository>, every file of the module comes back as
an absolute path outside the execution root, and Bazel refuses the compile ("absolute path
inclusion(s) found"). From a real folder in the output base, the resolved path always ends with
the relative one, so it is never shorter. Run it before anything builds in SOURCE_DIR: the
archive is the folder as it is then. Exit 2 when the inputs aren't as described.
"""
import base64
import gzip
import hashlib
import io
import os
import pathlib
import re
import sys
import tarfile


def refuse(msg):
    print("real_path_override: " + msg, file=sys.stderr)
    sys.exit(2)


if len(sys.argv) != 5:
    refuse("usage: real_path_override.py MODULE_FILE MODULE_NAME SOURCE_DIR ARCHIVE")
module_file, name, source, archive = sys.argv[1:]
if not re.fullmatch(r"[a-z][a-z0-9._-]*", name):
    refuse("module name %r" % name)
if not os.path.isdir(source):
    refuse("no folder " + source)

text = open(module_file, encoding="utf-8").read()
pattern = re.compile(
    r'local_path_override\(\s*module_name\s*=\s*"%s",\s*path\s*=\s*"([^"]*)",?\s*\)\n?' % re.escape(name))
found = pattern.findall(text)
if len(found) != 1:
    refuse("%s has %d local_path_override for %s, not 1" % (module_file, len(found), name))
named = os.path.join(os.path.dirname(os.path.abspath(module_file)), found[0])
if os.path.realpath(named) != os.path.realpath(source):
    refuse("the override's path %r is %s, not %s" % (found[0], os.path.realpath(named), os.path.realpath(source)))

# The archive, built in memory so that a folder holding ARCHIVE can't pack it into itself.
raw = io.BytesIO()
with tarfile.open(fileobj=raw, mode="w", format=tarfile.PAX_FORMAT) as tar:
    def norm(info):
        info.uid = info.gid = 0
        info.uname = info.gname = ""
        info.mtime = 0
        return info
    for dirpath, dirnames, filenames in os.walk(source):
        dirnames.sort()
        for entry in sorted(dirnames) + sorted(filenames):
            path = os.path.join(dirpath, entry)
            rel = os.path.relpath(path, source).replace(os.sep, "/")
            if os.path.isdir(path) and not os.path.islink(path):
                tar.addfile(norm(tar.gettarinfo(path, rel)))
            else:
                info = norm(tar.gettarinfo(path, rel))
                if info.isfile():
                    with open(path, "rb") as f:
                        tar.addfile(info, f)
                else:
                    tar.addfile(info)
data = gzip.compress(raw.getvalue(), mtime=0)
with open(archive, "wb") as f:
    f.write(data)
integrity = "sha256-" + base64.b64encode(hashlib.sha256(data).digest()).decode()
url = pathlib.Path(os.path.abspath(archive)).as_uri()

override = (
    "# Written by the CI probe in place of local_path_override: the same folder, packed, so that\n"
    "# Bazel extracts it as real files instead of linking to it (probe/windows-dep-fixes/real_path_override.py).\n"
    "archive_override(\n"
    '    module_name = "%s",\n'
    '    integrity = "%s",\n'
    '    urls = ["%s"],\n'
    ")\n" % (name, integrity, url))
text = pattern.sub(lambda m: override, text, count=1)
open(module_file, "w", encoding="utf-8", newline="\n").write(text)
print("real_path_override: %s from %s (%d bytes, %s)" % (name, url, len(data), integrity))
