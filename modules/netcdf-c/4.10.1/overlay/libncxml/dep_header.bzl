"""A dependency's public header, served again at another path."""

load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")

def _dep_header_impl(ctx):
    compilation_context = ctx.attr.dep[CcInfo].compilation_context
    paths = [
        "{}/{}".format(directory, ctx.attr.header)
        for directory in compilation_context.includes.to_list() + compilation_context.system_includes.to_list()
    ]
    headers = [header for header in compilation_context.direct_public_headers if header.path in paths]
    if len(headers) != 1:
        fail("{} serves {} {} times through its include directories, not once".format(ctx.attr.dep.label, ctx.attr.header, len(headers)))
    output = ctx.actions.declare_file(ctx.attr.header)
    ctx.actions.symlink(output = output, target_file = headers[0])
    return [DefaultInfo(files = depset([output]))]

dep_header = rule(
    implementation = _dep_header_impl,
    doc = "Symlinks the header that `#include <header>` reaches through dep's include directories, at the same path in this package.",
    attrs = {
        "dep": attr.label(mandatory = True, providers = [CcInfo]),
        "header": attr.string(mandatory = True),
    },
)
