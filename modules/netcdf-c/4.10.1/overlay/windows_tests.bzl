"""Upstream's Windows test gates, as target_compatible_with values."""

# CMakeLists.txt's IF(NOT WIN32), and its "NOT MSVC AND NOT MINGW", which leaves out every Windows
# toolchain: CMake, upstream's only build for Microsoft's compiler, skips these on Windows.
NOT_WINDOWS = select({
    "@platforms//os:windows": ["@platforms//:incompatible"],
    "//conditions:default": [],
})

# ncdump/Makefile.am's "if !ISMINGW", for the MinGW-w64 toolchains that configure serves (MSYS2's
# shell sets ISMINGW). Microsoft's compilers, which CMake serves, still run these.
NOT_MINGW = select({
    Label("//:windows_clang_cl"): [],
    Label("//:windows_msvc_cl"): [],
    "@platforms//os:windows": ["@platforms//:incompatible"],
    "//conditions:default": [],
})
