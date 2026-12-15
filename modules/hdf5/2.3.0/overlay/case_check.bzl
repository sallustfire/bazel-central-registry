"""case_check(): no two targets of a package may differ only by case."""

def case_check():
    """Fails the package if two of its rules' names, or the files they declare, differ only by case.

    Windows' file systems ignore case, and macOS's do by default. A cc_binary and an sh_test named hl_test_ds and
    HL_test_ds both write hl/test/HL_test_ds.exe on Windows, where Bazel 7.4.0 stops with an action conflict, and
    both land in the test's runfiles directory on macOS, where the sandbox fails with "File exists". Here the same pair
    fails as the package loads, on every platform. A trailing .exe is ignored, since Windows gives one to every
    binary.

    Call it last in a BUILD file: it sees only the rules declared before it.
    """
    owners = {}
    for rule_name, rule in native.existing_rules().items():
        outs = rule.get("outs") or []
        out = rule.get("out")
        for label in [rule_name] + [str(file) for file in outs] + ([str(out)] if out else []):
            name = label.split(":")[-1]
            key = name.lower().removesuffix(".exe")
            if key in owners and owners[key][0] != name:
                fail("%s and %s differ only by case (rules %s and %s), and name one file where case is ignored" % (
                    owners[key][0],
                    name,
                    owners[key][1],
                    rule_name,
                ))
            owners[key] = (name, rule_name)
