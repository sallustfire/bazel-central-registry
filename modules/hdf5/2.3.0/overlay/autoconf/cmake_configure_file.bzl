"""# cmake_configure_file"""

load("@rules_cc_autoconf//autoconf:cc_autoconf_info.bzl", "CcAutoconfInfo")

def _merge(layer, sources):
    """`sources`' results by name: (file, is define, unquote); a define wins over a substitution."""
    merged = {}
    owners = {}
    for source in sources:
        unquoted = {name: True for name in source.unquoted_defines}
        for group, is_define in [(source.subst_results, False), (source.define_results, True)]:
            for name, file in group.items():
                if name in merged and merged[name][1] == is_define and merged[name][0] != file:
                    fail("{} `{}` comes from both {} and {}".format(layer, name, owners[name], source.owner))
                if name not in merged or is_define:
                    merged[name] = (file, is_define, name in unquoted)
                    owners[name] = source.owner
    return merged

def _variables(deps):
    """Each CMake variable the `deps` give: name to (result file, is define, unquote).

    Results come from every `CcAutoconfInfo` in `deps` and their transitive
    `deps`; defaults sit beneath them, as `autoconf_hdr` reads them. A define
    and a substitution of one name are one CMake variable: the define wins.
    """
    infos = depset(
        [dep[CcAutoconfInfo] for dep in deps],
        transitive = [dep[CcAutoconfInfo].deps for dep in deps],
    ).to_list()
    defaults = depset(transitive = [info.defaults for info in infos]).to_list()

    return _merge("Default", defaults) | _merge("Result", infos)

def _cmake_configure_file_impl(ctx):
    variables = _variables(ctx.attr.deps)
    for name in ctx.attr.unquote:
        if name not in variables:
            fail("unquote: no result named `{}` in deps".format(name))
        file, is_define, _ = variables[name]
        variables[name] = (file, is_define, True)
    manifest = ctx.actions.declare_file("{}.cmake_variables.json".format(ctx.label.name))
    ctx.actions.write(
        output = manifest,
        content = json.encode_indent({
            name: {"define": is_define, "path": file.path, "unquote": unquote}
            for name, (file, is_define, unquote) in variables.items()
        }, indent = "    ") + "\n",
    )

    args = ctx.actions.args()
    args.add("--manifest", manifest)
    args.add("--template", ctx.file.template)
    args.add("--output", ctx.outputs.out)
    if ctx.attr.at_only:
        args.add("--at-only")
    if ctx.attr.escape_quotes:
        args.add("--escape-quotes")

    ctx.actions.run(
        executable = ctx.executable._renderer,
        arguments = [args],
        inputs = [manifest, ctx.file.template] + [file for file, _, _ in variables.values()],
        outputs = [ctx.outputs.out],
        mnemonic = "CMakeConfigureFile",
        progress_message = "Configuring %{output}",
        toolchain = None,
    )
    return [DefaultInfo(files = depset([ctx.outputs.out]))]

cmake_configure_file = rule(
    implementation = _cmake_configure_file_impl,
    doc = """\
Render a CMake `configure_file()` template from the results of `autoconf` targets.

The variables are the defines and substitutions of `deps`, the checks of
`cmake_checks.bzl` among them. A define is set to the value `autoconf_hdr`
would write after its name, and is unset where `autoconf_hdr` would write
`#undef`; a substitution is set to its `@NAME@` value. The template is
rendered as `configure_file()` renders it in CMake 3.28:

- `#cmakedefine NAME rest` becomes `#define NAME rest` when NAME is true, and
  `/* #undef NAME */` when it is unset or one of CMake's false values (empty,
  `0`, `N`, `NO`, `OFF`, `FALSE`, `IGNORE`, `NOTFOUND`, `*-NOTFOUND`).
- `#cmakedefine01 NAME` becomes `#define NAME 1` or `#define NAME 0`.
- `@NAME@`, and `${NAME}` unless `at_only`, become the value, or nothing when
  NAME is unset.
- Lines end in `\\n`; a `\\r` before it is dropped.

A value is the text `autoconf_hdr` writes, so a C string literal keeps its
quotes: `autoconf_package_info` stores `PACKAGE_NAME` as `"name"`, where a
CMake script sets `name`. List such variables in `unquote` to drop the outer
quotes, as `AC_DEFINE_UNQUOTED` drops them.

`$ENV{NAME}` and `$CACHE{NAME}` stop the build: the action does not read the
environment, and there is no CMake cache. A template CMake rejects (an
unterminated `${`, a character a variable name can't hold) stops it too.

Example:

```python
load("@rules_cc_autoconf//autoconf:autoconf.bzl", "autoconf")
load("//autoconf:cmake_checks.bzl", "cmake_checks")
load("//autoconf:cmake_configure_file.bzl", "cmake_configure_file")

autoconf(
    name = "checks",
    checks = cmake_checks.check_include_file("unistd.h", "HAVE_UNISTD_H") +
             cmake_checks.check_type_size("long", "SIZEOF_LONG"),
)

cmake_configure_file(
    name = "config",
    out = "config.h",
    at_only = True,
    template = "config.h.in",
    deps = [":checks"],
)
```
""",
    attrs = {
        "at_only": attr.bool(
            doc = "`configure_file(... @ONLY)`: replace `@NAME@` only, leaving `${NAME}` as written.",
            default = False,
        ),
        "deps": attr.label_list(
            doc = "`autoconf` targets whose results, and their dependencies' results, are the variables.",
            providers = [CcAutoconfInfo],
        ),
        "escape_quotes": attr.bool(
            doc = "`configure_file(... ESCAPE_QUOTES)`: write each `\"` of a replaced value as `\\\"`.",
            default = False,
        ),
        "out": attr.output(
            doc = "The rendered file.",
            mandatory = True,
        ),
        "template": attr.label(
            doc = "The `configure_file()` input.",
            allow_single_file = True,
            mandatory = True,
        ),
        "unquote": attr.string_list(
            doc = "Variables whose value is a C string literal (`autoconf_package_info`'s): the outer quotes are dropped.",
        ),
        "_renderer": attr.label(
            cfg = "exec",
            executable = True,
            default = Label("//autoconf/private/cmake:cmake_configure_file"),
        ),
    },
)
