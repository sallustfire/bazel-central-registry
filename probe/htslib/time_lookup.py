"""How long each Python on this machine takes to start upstream's mock HTTP server, and why.

  time_lookup.py WHERE SERVER FIXED_SERVER

Prints a Markdown table with a row for each Python, in seconds: its own start, its lookup of the name
of 127.0.0.1 (what HTTPServer does as it binds), and the time until the server prints its port, as
upstream ships it and as the module patches it. The first row is the Python that `python3` means
here, which is the one the test runs. Outside a test, it also looks for what sets a quick Python apart
from a slow one: who signed it, the macOS that it was built for, the same lookup as root, and the same
lookup by programs that aren't Python. Everything runs one at a time, and nothing runs over LIMIT.
"""

import glob
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time

LIMIT = 100
LOOKUP = 'import socket, time; t = time.time(); n = socket.getfqdn("127.0.0.1"); print("%.2f" % (time.time() - t), n)'


def run(*command):
    """The command's output and its time in seconds; the output is None if it failed or ran over LIMIT."""
    start = time.time()
    try:
        done = subprocess.run(
            command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=LIMIT
        )
        out = done.stdout.decode(errors="replace").strip() if done.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        out = None
    return out, time.time() - start


def took(result):
    out, seconds = result
    return "%.2f" % seconds if out is not None else "failed after %.0f" % seconds


def pythons():
    """Every python3 in the usual places, each program once, `python3` itself first."""
    found = [shutil.which("python3")]
    for folder in [*os.get_exec_path(), "/usr/bin", "/usr/local/bin", "/opt/homebrew/bin",
                   "/Library/Frameworks/Python.framework/Versions/*/bin",
                   os.path.expanduser("~/hostedtoolcache/Python/*/*/bin")]:  # fmt: skip
        found += sorted(glob.glob(folder + "/python3")) + sorted(glob.glob(folder + "/python3.[0-9]*"))
    once = {}
    for path in found:
        if path and not path.endswith("-config") and os.access(path, os.X_OK):
            once.setdefault(os.path.realpath(path), path)
    return list(once.values())


def server(python, script):
    """Seconds until the server prints its port, which is what the test waits for."""
    with tempfile.NamedTemporaryFile() as served:
        start = time.time()
        command = [python, script, "--mode", "normal", "--file", served.name, "--port", "0"]
        process = subprocess.Popen(command, stdout=subprocess.PIPE)
        killer = threading.Timer(LIMIT, process.kill)
        killer.start()
        port = process.stdout.readline().strip()
        seconds = time.time() - start
        killer.cancel()
        process.kill()
        process.wait()
    return "%.2f" % seconds if port.isdigit() else "failed after %.0f" % seconds


def origin(python):
    """Who signed the program that really runs, and the macOS it was built for and with."""
    program = run(python, "-c", "import os; os.system('ps -o comm= -p %d' % os.getpid())")[0] or python
    signed = run("codesign", "-dvv", program)[0] or "not signed"
    signed = [l for l in signed.splitlines() if l.startswith(("Signature=", "Authority=", "Platform id", "not "))]
    load = run("otool", "-l", program)[0] or ""
    built = re.search(r"LC_(?:BUILD_VERSION|VERSION_MIN_MACOSX)\n(?:.*\n)*?\s+(?:minos|version) (\S+)\n\s+sdk (\S+)", load)
    return "%s: %s; %s" % (program, ", ".join(signed[:2]), "for macOS %s, with SDK %s" % built.groups() if built else "?")


def main():
    where, upstream, fixed = sys.argv[1:]
    found = pythons()
    print("| %s: Python | version | start | name lookup | upstream's server | fixed server |" % where)
    print("|---|---|---|---|---|---|", flush=True)
    for python in found:
        version = (run(python, "-V")[0] or "?").replace("Python ", "")
        start = took(run(python, "-c", "pass"))
        lookup = run(python, "-c", LOOKUP)
        lookup = lookup[0] or took(lookup)
        cells = (python, version, start, lookup, server(python, upstream), server(python, fixed))
        print("| %s |" % " | ".join(cells), flush=True)
    if "TEST_TMPDIR" in os.environ:
        return

    print("\n| The same lookup by | seconds, and the name it got |\n|---|---|", flush=True)
    for python in found[:1] + [p for p in found[1:] if p == "/usr/bin/python3"]:
        out = run("sudo", "-n", python, "-c", LOOKUP)
        print("| %s as root | %s |" % (python, out[0] or took(out)), flush=True)
    for perl in dict.fromkeys(["/usr/bin/perl", shutil.which("perl") or "/usr/bin/perl"]):
        out = run(perl, "-MSocket", "-e", 'print scalar(gethostbyaddr(inet_aton("127.0.0.1"), AF_INET)) // "none"')
        print("| %s | %s %s |" % (perl, took(out), out[0]), flush=True)
    with tempfile.TemporaryDirectory() as folder:
        source = pathlib.Path(folder, "lookup.c")
        source.write_text(
            "#include <arpa/inet.h>\n#include <netdb.h>\n#include <stdio.h>\n#include <sys/socket.h>\n"
            'int main(void) { struct in_addr a; inet_pton(AF_INET, "127.0.0.1", &a);\n'
            'struct hostent *h = gethostbyaddr(&a, sizeof a, AF_INET); puts(h ? h->h_name : "none"); return 0; }\n'
        )
        program = str(source.with_suffix(""))
        run("cc", "-o", program, str(source))
        out = run(program)
        print("| a C program built here | %s %s |" % (took(out), out[0]), flush=True)
    hosts = [l.split("#")[0].split() for l in open("/etc/hosts") if l.startswith("127.0.0.1")]
    print("\n- /etc/hosts gives 127.0.0.1 the names: %s" % "; ".join(" ".join(h[1:]) for h in hosts))
    if shutil.which("codesign"):
        for python in found:
            print("- %s runs %s" % (python, origin(python)), flush=True)


main()
