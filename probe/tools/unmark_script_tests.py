"""Lifts the Windows marker from a module's script tests, in a copy of its fetched tree.

Usage: unmark_script_tests.py BUILD_FILE COUNT

BUILD_FILE is the copy's test/BUILD.bazel. Each sh_test there whose target_compatible_with makes
it incompatible with Windows, either written out or through a name bound to such a select(),
loses that attribute; nothing else in the file changes. Fails unless exactly COUNT sh_tests
changed, so a module that gains, loses or re-spells a marker shows here rather than in a quiet
run of fewer tests.

For a report-only step: the module's own commit keeps its markers, and this copy is built with
--override_module to see whether those tests build and run on a Windows host.
"""
import re
import sys

WINDOWS_ONLY_SELECT = (
    r'select\(\{\s*"@platforms//os:windows":\s*\["@platforms//:incompatible"\],\s*'
    r'"//conditions:default":\s*\[\],?\s*\}\)'
)


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: unmark_script_tests.py BUILD_FILE COUNT")
    path, want = sys.argv[1], int(sys.argv[2])
    with open(path, encoding="utf-8") as f:
        text = f.read()
    # Names bound at the top level to the Windows-only select().
    names = re.findall(r"^([A-Z_][A-Z0-9_]*)\s*=\s*" + WINDOWS_ONLY_SELECT, text, flags=re.M)
    attr = re.compile(
        r"\n\s*target_compatible_with\s*=\s*(?:%s|%s),"
        % (WINDOWS_ONLY_SELECT, "|".join(map(re.escape, names)) or "(?!)"))
    changed = []

    def unmark(m):
        block = m.group(0)
        new, n = attr.subn("", block)
        if n:
            changed.append(re.search(r'name\s*=\s*"([^"]+)"', block).group(1))
        return new

    text = re.sub(r"^sh_test\(\n.*?^\)", unmark, text, flags=re.M | re.S)
    print("Windows marker lifted from %d sh_tests: %s" % (len(changed), " ".join(changed)))
    if len(changed) != want:
        sys.exit("expected %d, found %d" % (want, len(changed)))
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


if __name__ == "__main__":
    main()
