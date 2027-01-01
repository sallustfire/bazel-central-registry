"""library_archive(): a cc_library's static archive, as a test's data, with none of the library's runfiles."""

def _library_archive_impl(ctx):
    archive = ctx.attr.library[OutputGroupInfo].archive
    return [DefaultInfo(files = archive, runfiles = ctx.runfiles(transitive_files = archive))]

library_archive = rule(
    implementation = _library_archive_impl,
    doc = """The archive output group of LIBRARY, and nothing else.

A filegroup with output_group = "archive" gives the same file, but a filegroup also passes on its sources' runfiles,
and on Bazel 9 and 10 (rules_cc's cc_library; not on 7.4.0) a cc_library's runfiles hold its dynamic library. A test
with that filegroup as data then builds the library's DLL on Windows, where MSVC links a cc_library's DLL without its
dependencies and fails on their symbols (zlib's, for HDF5). Nothing else in the module asks for that DLL.
""",
    attrs = {
        "library": attr.label(mandatory = True),
    },
)
