"""autoconf_copts: compile flags from check results, at build time.

A copy of the flag half of rules_cc_autoconf's `autoconf_copts`, on the ruleset's public API
alone, until a release of rules_cc_autoconf carries the rule. It takes the same attributes for
flags (`copts`, `deps`, `make_variable`), so a BUILD file that uses it changes only the label it
loads from. What it leaves out: `defines`, `default_deps`, and conditions other than one result
name, negated or not.

configure adds a flag such as `-fno-strict-aliasing` to `CFLAGS` only when its test passes. A
check's result is an action output, unknown at analysis time, so the flags whose result holds go
into a response file that the compile reads as `@file`:

```python
autoconf_copts(
    name = "copts",
    copts = {"-fno-strict-aliasing": "HAVE_FLAG__FNO_STRICT_ALIASING"},
    deps = [":checks"],
)

cc_library(
    name = "lib",
    srcs = ["lib.c"],
    additional_compiler_inputs = [":copts"],
    copts = ["$(AUTOCONF_COPTS)"],
    toolchains = [":copts"],
)
```

The flags apply to the target's own sources, as its `copts` do, and not to its dependents. The
response file goes in `additional_compiler_inputs`, where Bazel keeps it in each compile's cache
key. In `deps` it would reach the compile as a header, and Bazel drops a header that the
compiler's dependency list doesn't name from that key once the compile has run: a response file
is never named there, so a changed flag list would leave the compiles as they were. Bazel 7's
`cc_binary` and `cc_test` lack `additional_compiler_inputs`: they take this target in `deps`.
Under msvc-cl no flag can be applied: Bazel's MSVC toolchain passes every compile through its own
parameter file, and cl.exe does not read a response file named inside another. A flag whose
condition holds there stops the build with a message that names it.
"""

load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cpp_toolchain", "use_cc_toolchain")
load("@rules_cc//cc/common:cc_common.bzl", "cc_common")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load("@rules_cc_autoconf//autoconf:cc_autoconf_info.bzl", "CcAutoconfInfo")

def _results(deps):
    """Every result name the `deps` carry, transitively, to its result file."""
    infos = depset(
        [dep[CcAutoconfInfo] for dep in deps],
        transitive = [dep[CcAutoconfInfo].deps for dep in deps],
    ).to_list()
    results = {}
    for info in infos:
        for bucket in (info.cache_results, info.define_results, info.subst_results):
            for name, result in bucket.items():
                results.setdefault(name, {})[result.path] = result
    return results

def _condition(flag, condition):
    """The one result name a condition reads, `NAME` or `!NAME`, and the condition as copts_gen takes it."""
    name = condition.strip()
    negate = name.startswith("!")
    if negate:
        name = name[1:].strip()
    if not name or not name.replace("_", "a").isalnum():
        fail("The condition `{}` of `{}` is not one result name: this copy of autoconf_copts takes `NAME` or `!NAME` only.".format(condition, flag))
    return name, ("!" if negate else "") + name

def _autoconf_copts_impl(ctx):
    cc_toolchain = find_cpp_toolchain(ctx)
    compiler = cc_toolchain.compiler
    if compiler == "msvc-cl":
        dialect = "msvc"
    elif compiler == "clang-cl":
        dialect = "windows"
    else:
        dialect = "gnu"

    flags_file = None
    if ctx.attr.copts:
        results = _results(ctx.attr.deps)
        flags_file = ctx.actions.declare_file(ctx.label.name + ".copts")
        args = ctx.actions.args()
        inputs = {}
        for flag, condition in ctx.attr.copts.items():
            name, normalized = _condition(flag, condition)
            if name not in results:
                fail("Copt `{}` requires `{}`, which no deps of `{}` provide. Available: {}".format(
                    flag,
                    name,
                    ctx.label,
                    sorted(results.keys()),
                ))
            if len(results[name]) != 1:
                fail("Copt `{}` requires `{}`, which resolves to distinct results across deps of `{}`: {}".format(
                    flag,
                    name,
                    ctx.label,
                    sorted(results[name].keys()),
                ))
            if name not in inputs:
                inputs[name] = results[name].values()[0]
                args.add("--dep", "{}={}".format(name, inputs[name].path))
            args.add_all(["--copt", flag, normalized])
        args.add("--dialect", dialect)
        args.add("--output", flags_file)
        ctx.actions.run(
            executable = ctx.executable._copts_gen,
            arguments = [args],
            inputs = inputs.values(),
            outputs = [flags_file],
            mnemonic = "CcAutoconfCopts",
            progress_message = "Selecting compile flags for %{label}",
            toolchain = None,
        )

    words = []
    if flags_file and dialect != "msvc":
        words.append("@" + flags_file.path)

    # The response file is never included. A target that lists this one in `deps` rather than in
    # `additional_compiler_inputs` still gets it as an input of its compiles, as a header. Under
    # msvc-cl it is not read, but its action still runs, so a flag that cannot be applied stops
    # the build rather than being dropped.
    cc_info = CcInfo(compilation_context = cc_common.create_compilation_context(
        headers = depset([flags_file] if flags_file else []),
    ))
    return [
        DefaultInfo(files = depset([flags_file] if flags_file else [])),
        cc_info,
        platform_common.TemplateVariableInfo({ctx.attr.make_variable: " ".join(words)}),
    ]

autoconf_copts = rule(
    implementation = _autoconf_copts_impl,
    doc = """\
Turn check results into compile flags.

A `cc_*` target lists this target in `toolchains` and `additional_compiler_inputs` (or `deps`, see
the module docs), and puts
`"$(AUTOCONF_COPTS)"` (see `make_variable`) in its `copts`. The variable expands to
`@<response file>`, but to nothing under msvc-cl.
""",
    attrs = {
        "copts": attr.string_dict(
            doc = """\
Compiler flag -> the result name under which it applies: true when the check succeeded with a
value other than empty, `0` or `false`; `!NAME` for its opposite. A flag whose condition holds
goes into the response file, in the order given. Gate a flag on its own
`AC_CHECK_C_COMPILER_FLAG` for configure's "add it if the compiler takes it".
""",
        ),
        "deps": attr.label_list(
            doc = "`autoconf` targets providing check results.",
            mandatory = True,
            providers = [CcAutoconfInfo],
        ),
        "make_variable": attr.string(
            doc = "The make variable the flags are read through, for a target that uses two `autoconf_copts`.",
            default = "AUTOCONF_COPTS",
        ),
        "_copts_gen": attr.label(
            cfg = "exec",
            executable = True,
            default = Label("//autoconf/private/copts_gen"),
        ),
    },
    fragments = ["cpp"],
    provides = [CcInfo, platform_common.TemplateVariableInfo],
    toolchains = use_cc_toolchain(),
)
