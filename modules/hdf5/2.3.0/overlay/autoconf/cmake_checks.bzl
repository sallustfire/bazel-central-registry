"""# cmake_checks

CMake's configure checks for the `autoconf` rule, evaluated at build time with
the target's C or C++ toolchain like every rules_cc_autoconf check.

Each macro takes CMake's arguments and returns a list of checks for `checks`.
It compiles and links the program CMake 3.28's module of the same name builds
(from `Modules/` of CMake's source), and stores its result under CMake's
variable name with CMake's values: 1 when it passes, and unset when it fails,
which `cmake_configure_file` renders as CMake renders an empty result. Like
`try_compile()`, every check links, header checks included.

CMake's `CMAKE_REQUIRED_*` state maps onto the arguments every macro takes:

| CMake | Here |
|---|---|
| `CMAKE_REQUIRED_DEFINITIONS`, `CMAKE_REQUIRED_FLAGS` | `copts` (`-DNAME=value`), or the `autoconf` target's `copts` |
| `CMAKE_REQUIRED_INCLUDES` | `copts` (`-I<dir>`), or `cc_deps` of the `autoconf` target |
| `CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS` | `linkopts`, or `cc_deps` of the `autoconf` target |

A CMake script reads earlier results (`if(HAVE_FOO)`) where these checks use
`compile_defines` and `requires`, as the `checks.AC_*` macros do: each named
result is `#define`d before the program, as 1 when it passed and 0 when it
failed, so a program tests it with `#if`, not `#ifdef`.

Example:

```python
load("@rules_cc_autoconf//autoconf:autoconf.bzl", "autoconf")
load("//autoconf:cmake_checks.bzl", "cmake_checks")

autoconf(
    name = "checks",
    checks = cmake_checks.check_include_file("unistd.h", "HAVE_UNISTD_H") +
             cmake_checks.check_function_exists("fork", "HAVE_FORK") +
             cmake_checks.check_type_size("off_t", "SIZEOF_OFF_T") +
             cmake_checks.test_big_endian("WORDS_BIGENDIAN"),
)
```
"""

load("@rules_cc_autoconf//autoconf:checks.bzl", "checks")

# The test programs below are CMake 3.28's, from its Modules/ directory.
# Copyright 2000-2023 Kitware, Inc. and Contributors. Distributed under the
# OSI-approved BSD 3-Clause License: see the accompanying file LICENSE.cmake
# for its conditions and disclaimer, or https://cmake.org/licensing.

def _language(language):
    if language not in ("c", "cpp"):
        fail("language must be \"c\" or \"cpp\", not {}".format(repr(language)))
    return language

def _with(check, **fields):
    """`check` (a `checks.AC_*` result) with `fields` set where they are not `None`.

    For the fields of rules_cc_autoconf's check schema that the `checks.AC_*`
    macro has no argument for (`compile_defines` on `AC_CHECK_SIZEOF`).
    """
    decoded = json.decode(check)
    for key, value in fields.items():
        if value:
            decoded[key] = value
    return json.encode(decoded)

def _link(variable, code, language, copts, linkopts, compile_defines, requires):
    return checks.AC_TRY_LINK(
        name = variable,
        define = variable,
        code = code,
        language = _language(language),
        copts = copts,
        linkopts = linkopts,
        compile_defines = compile_defines,
        requires = requires,
    )

# Modules/CheckIncludeFile.c.in and CheckIncludeFile.cxx.in.
_CHECK_INCLUDE_FILE_C = """\
#include <{}>

#ifdef __CLASSIC_C__
int main()
{{
  return 0;
}}
#else
int main(void)
{{
  return 0;
}}
#endif
"""

_CHECK_INCLUDE_FILE_CXX = """\
#include <{}>

int main()
{{
  return 0;
}}
"""

# Modules/CheckFunctionExists.c, with the `-DCHECK_FUNCTION_EXISTS=<function>`
# CMake passes on the command line as its first line.  CheckLibraryExists
# builds it too.
_CHECK_FUNCTION_EXISTS = """\
#define CHECK_FUNCTION_EXISTS {}
#ifdef CHECK_FUNCTION_EXISTS

#  ifdef __cplusplus
extern "C"
#  endif
  char
  CHECK_FUNCTION_EXISTS(void);
#  ifdef __CLASSIC_C__
int main()
{{
  int ac;
  char* av[];
#  else
int main(int ac, char* av[])
{{
#  endif
  CHECK_FUNCTION_EXISTS();
  if (ac > 1000) {{
    return *av[0];
  }}
  return 0;
}}

#else /* CHECK_FUNCTION_EXISTS */

#  error "CHECK_FUNCTION_EXISTS has to specify the function"

#endif /* CHECK_FUNCTION_EXISTS */
"""

# Modules/CheckVariableExists.c, with its `-DCHECK_VARIABLE_EXISTS=<variable>`.
_CHECK_VARIABLE_EXISTS = """\
#define CHECK_VARIABLE_EXISTS {}
#ifdef CHECK_VARIABLE_EXISTS

extern int CHECK_VARIABLE_EXISTS;

#  ifdef __CLASSIC_C__
int main()
{{
  int ac;
  char* av[];
#  else
int main(int ac, char* av[])
{{
#  endif
  if (ac > 1000) {{
    return *av[0];
  }}
  return CHECK_VARIABLE_EXISTS;
}}

#else /* CHECK_VARIABLE_EXISTS */

#  error "CHECK_VARIABLE_EXISTS has to specify the variable"

#endif /* CHECK_VARIABLE_EXISTS */
"""

def _check_include_file(
        include,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        compile_defines = None,
        requires = None):
    """`check_include_file(<include> <variable>)`: does `#include <include>` build?

    Args:
        include: The header, as written between `<` and `>`.
        variable: The result's name: 1, or unset.
        language: `"c"`, or `"cpp"` for `check_include_file_cxx()`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        compile_defines: Earlier results to `#define` before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    template = _CHECK_INCLUDE_FILE_CXX if _language(language) == "cpp" else _CHECK_INCLUDE_FILE_C
    return [_link(variable, template.format(include), language, copts, linkopts, compile_defines, requires)]

def _check_include_file_cxx(include, variable, **kwargs):
    """`check_include_file_cxx(<include> <variable>)`: `check_include_file` in C++.

    Args:
        include: The header, as written between `<` and `>`.
        variable: The result's name: 1, or unset.
        **kwargs: As for `check_include_file`.

    Returns:
        A list of checks.
    """
    return _check_include_file(include, variable, language = "cpp", **kwargs)

def _check_include_files(
        includes,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        compile_defines = None,
        requires = None):
    """`check_include_files("<includes>" <variable> [LANGUAGE <lang>])`: do the headers build together?

    An entry of `includes` that starts with `#` is written into the program as
    it is, so a list can depend on earlier results the way a CMake script
    grows its list: `["#if HAVE_A_H\\n#include <a.h>\\n#endif", "b.h"]` with
    `compile_defines = ["HAVE_A_H"]`.

    Args:
        includes: The headers, in order.
        variable: The result's name: 1, or unset.
        language: `"c"` or `"cpp"`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        compile_defines: Earlier results to `#define` before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    code = "/* */\n" + "".join([
        include + "\n" if include.startswith("#") else "#include <{}>\n".format(include)
        for include in includes
    ]) + "\n\nint main(void){return 0;}\n"
    return [_link(variable, code, language, copts, linkopts, compile_defines, requires)]

def _check_function_exists(
        function,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        compile_defines = None,
        requires = None):
    """`check_function_exists(<function> <variable>)`: does a call to `char function(void)` link?

    Args:
        function: The function.
        variable: The result's name: 1, or unset.
        language: `"c"`, or `"cpp"` where CMake has no C compiler enabled.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        compile_defines: Earlier results to `#define` before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    return [_link(variable, _CHECK_FUNCTION_EXISTS.format(function), language, copts, linkopts, compile_defines, requires)]

def _check_library_exists(
        library,
        function,
        location,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        requires = None):
    """`check_library_exists(<library> <function> <location> <variable>)`: does `function` link from `library`?

    The library is linked the way rules_cc_autoconf's `AC_CHECK_LIB` links
    one: `-l<library>`, or `<library>.lib` with MSVC.

    Args:
        library: The library, without `lib` or a suffix.
        function: The function.
        location: CMake's link directory; only `""` is accepted: give a
            directory as `-L` in `linkopts`, or the library through `cc_deps`.
        variable: The result's name: 1, or unset.
        language: `"c"` or `"cpp"`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    if location:
        fail("check_library_exists: give the location {} through linkopts or cc_deps".format(repr(location)))
    return [checks.AC_CHECK_LIB(
        library,
        function,
        name = variable,
        define = variable,
        code = _CHECK_FUNCTION_EXISTS.format(function),
        language = _language(language),
        copts = copts,
        linkopts = linkopts,
        requires = requires,
    )]

def _symbol_program(symbol, files):
    """Modules/CheckSymbolExists.cmake's program."""
    code = "/* */\n" + "".join(["#include <{}>\n".format(file) for file in files])
    code += "\nint main(int argc, char** argv)\n{\n  (void)argv;"
    non_macro = "return ((int*)(&{}))[argc];".format(symbol)
    if symbol and (symbol[0].isalpha() or symbol[0] == "_") and symbol.replace("_", "a").isalnum():
        code += "\n#ifndef {}\n  {}\n#else\n  (void)argc;\n  return 0;\n#endif".format(symbol, non_macro)
    else:
        code += "\n  " + non_macro
    return code + "\n}\n"

def _check_symbol_exists(
        symbol,
        files,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        compile_defines = None,
        requires = None):
    """`check_symbol_exists(<symbol> "<files>" <variable>)`: is `symbol` a macro, or an object or function that links?

    Args:
        symbol: The symbol.
        files: The headers to include.
        variable: The result's name: 1, or unset.
        language: `"c"`, or `"cpp"` for `check_cxx_symbol_exists()`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        compile_defines: Earlier results to `#define` before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    return [_link(variable, _symbol_program(symbol, files), language, copts, linkopts, compile_defines, requires)]

def _check_cxx_symbol_exists(symbol, files, variable, **kwargs):
    """`check_cxx_symbol_exists(<symbol> "<files>" <variable>)`: `check_symbol_exists` in C++.

    Args:
        symbol: The symbol.
        files: The headers to include.
        variable: The result's name: 1, or unset.
        **kwargs: As for `check_symbol_exists`.

    Returns:
        A list of checks.
    """
    return _check_symbol_exists(symbol, files, variable, language = "cpp", **kwargs)

def _check_variable_exists(
        name,
        variable,
        *,
        copts = None,
        linkopts = None,
        requires = None):
    """`check_variable_exists(<name> <variable>)`: does `extern int name` link?

    Args:
        name: The variable to look for.
        variable: The result's name: 1, or unset.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    return [_link(variable, _CHECK_VARIABLE_EXISTS.format(name), "c", copts, linkopts, None, requires)]

def _check_source_compiles(
        code,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        compile_defines = None,
        requires = None):
    """`check_c_source_compiles(<code> <variable>)`: does `code` compile and link?

    `FAIL_REGEX` is not supported: a check here does not see the compiler's output.

    Args:
        code: The program.
        variable: The result's name: 1, or unset.
        language: `"c"`, or `"cpp"` for `check_cxx_source_compiles()`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        compile_defines: Earlier results to `#define` before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    return [_link(variable, code, language, copts, linkopts, compile_defines, requires)]

def _check_cxx_source_compiles(code, variable, **kwargs):
    """`check_cxx_source_compiles(<code> <variable>)`: `check_c_source_compiles` in C++.

    Args:
        code: The program.
        variable: The result's name: 1, or unset.
        **kwargs: As for `check_c_source_compiles`.

    Returns:
        A list of checks.
    """
    return _check_source_compiles(code, variable, language = "cpp", **kwargs)

def _check_struct_has_member(
        struct,
        member,
        headers,
        variable,
        *,
        language = "c",
        copts = None,
        linkopts = None,
        compile_defines = None,
        requires = None):
    """`check_struct_has_member(<struct> <member> "<headers>" <variable>)`: does `struct` have `member`?

    Args:
        struct: The type, `"struct tm"` for example.
        member: The member.
        headers: The headers to include.
        variable: The result's name: 1, or unset.
        language: `"c"` or `"cpp"`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        linkopts: Linker flags (`CMAKE_REQUIRED_LIBRARIES`, `CMAKE_REQUIRED_LINK_OPTIONS`).
        compile_defines: Earlier results to `#define` before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    code = "\n{}\nint main()\n{{\n  (void)sizeof((({} *)0)->{});\n  return 0;\n}}\n".format(
        "".join(["#include <{}>\n".format(header) for header in headers]),
        struct,
        member,
    )
    return [_link(variable, code, language, copts, linkopts, compile_defines, requires)]

def _check_type_size(
        type_name,
        variable,
        *,
        builtin_types_only = False,
        extra_include_files = None,
        language = "c",
        copts = None,
        compile_defines = None,
        requires = None):
    """`check_type_size(<type> <variable> [BUILTIN_TYPES_ONLY] [LANGUAGE <lang>])`: what is `sizeof(type)`?

    Sets `variable` to the size, and `HAVE_<variable>` to `TRUE`, or leaves
    `variable` unset and sets `HAVE_<variable>` to `FALSE`. Unless
    `builtin_types_only`, it also checks for `sys/types.h`, `stdint.h` and
    `stddef.h` (`cstdint` and `cstddef` for a C++ `std::` type) as CMake does,
    under CMake's names (`HAVE_STDINT_H`), and includes those it finds.

    The size is found by compiling, as `checks.AC_CHECK_SIZEOF` finds it, where
    CMake reads it out of a linked binary; `<stddef.h>` is always included,
    as `AC_CHECK_SIZEOF` includes it. A size that differs between the
    architectures of one compile (CMake's `<variable>_KEYS`) is not supported.

    Args:
        type_name: The type.
        variable: The size's name.
        builtin_types_only: Include no standard header.
        extra_include_files: `CMAKE_EXTRA_INCLUDE_FILES`: more headers, included as `"<file>"`.
        language: `"c"` or `"cpp"`.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        compile_defines: Earlier results the type reads, `#define`d before the program.
        requires: Results that must be true for the check to run; else it fails.

    Returns:
        A list of checks.
    """
    result = []
    headers = []
    if not builtin_types_only:
        if language == "cpp" and type_name.startswith("std::"):
            standard = [("sys/types.h", "HAVE_SYS_TYPES_H"), ("cstdint", "HAVE_CSTDINT"), ("cstddef", "HAVE_CSTDDEF")]
        else:
            standard = [("sys/types.h", "HAVE_SYS_TYPES_H"), ("stdint.h", "HAVE_STDINT_H"), ("stddef.h", "HAVE_STDDEF_H")]
        for header, have in standard:
            result.extend(_check_include_file(header, have, language = language, copts = copts))
            headers.append("#if {}\n#include <{}>\n#endif".format(have, header))
        compile_defines = [have for _, have in standard] + (compile_defines or [])
    headers.extend(['#include "{}"'.format(header) for header in extra_include_files or []])
    result.append(_with(
        checks.AC_CHECK_SIZEOF(
            type_name,
            name = variable,
            define = variable,
            includes = headers,
            language = _language(language),
            copts = copts,
            requires = requires,
        ),
        compile_defines = compile_defines,
    ))
    result.append(checks.AC_DEFINE(
        "HAVE_" + variable,
        condition = variable,
        if_true = "TRUE",
        if_false = "FALSE",
    ))
    return result

# The compiler's own answer, as CMake 3.28's compiler ABI check finds it in
# the object it compiles: GCC and Clang predefine __BYTE_ORDER__, and every
# Windows target is little-endian.
_BIG_ENDIAN = """\
#if !(defined(__BYTE_ORDER__) && defined(__ORDER_BIG_ENDIAN__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__)
#error not big-endian
#endif
int main(void) { return 0; }
"""

_KNOWN_BYTE_ORDER = """\
#if !(defined(__BYTE_ORDER__) && defined(__ORDER_BIG_ENDIAN__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__) && \\
    !(defined(__BYTE_ORDER__) && defined(__ORDER_LITTLE_ENDIAN__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__) && \\
    !defined(_WIN32)
#error unknown byte order
#endif
int main(void) { return 0; }
"""

def _test_big_endian(variable, *, copts = None):
    """`test_big_endian(<variable>)`: 1 on a big-endian target, else 0.

    The build stops where the compiler names no byte order and the target is
    not Windows.

    Args:
        variable: The result's name.
        copts: Compiler flags.

    Returns:
        A list of checks.
    """
    probe = variable + "_PROBE"
    return [
        checks.AC_TRY_COMPILE(
            name = variable + "_KNOWN",
            define = variable + "_KNOWN",
            code = _KNOWN_BYTE_ORDER,
            copts = copts,
            error = "test_big_endian: the compiler names no byte order (__BYTE_ORDER__)",
        ),
        checks.AC_TRY_COMPILE(
            name = probe,
            define = probe,
            code = _BIG_ENDIAN,
            copts = copts,
            requires = [variable + "_KNOWN"],
        ),
        checks.AC_DEFINE(variable, condition = probe, if_true = 1, if_false = 0),
    ]

# Modules/FindThreads.cmake's PTHREAD_C_CXX_TEST_SOURCE.
_PTHREAD_C_CXX_TEST_SOURCE = """\
#include <pthread.h>

static void* test_func(void* data)
{
  return data;
}

int main(void)
{
  pthread_t thread;
  pthread_create(&thread, NULL, test_func, NULL);
  pthread_detach(thread);
  pthread_cancel(thread);
  pthread_join(thread, NULL);
  pthread_atfork(NULL, NULL, NULL);
  pthread_exit(NULL);

  return 0;
}
"""

# Modules/CheckForPthreads.c.
_CHECK_FOR_PTHREADS = """\
#include <pthread.h>

void* start_routine(void* args)
{
  return args;
}

int main(void)
{
  /* This is a compile and link test, no code to actually run things. */
  pthread_t thread;
  pthread_create(&thread, 0, start_routine, 0);
  pthread_join(thread, 0);
  return 0;
}
"""

def _find_threads(*, prefer_pthread_flag = False, copts = None, requires = None):
    """`find_package(Threads)` for POSIX threads: is `pthread_create` in libc, a flag or a library away?

    Runs FindThreads' checks in its order and under its names: pthreads in
    libc (`CMAKE_HAVE_LIBC_PTHREAD`); then, with `prefer_pthread_flag`
    (`THREADS_PREFER_PTHREAD_FLAG`), the `-pthread` flag
    (`THREADS_HAVE_PTHREAD_ARG`); then the libraries `pthreads`
    (`CMAKE_HAVE_PTHREADS_CREATE`) and `pthread` (`CMAKE_HAVE_PTHREAD_CREATE`).
    Each later check runs only when every earlier one failed.

    `CMAKE_USE_PTHREADS_INIT` and `Threads_FOUND` are 1 when one passed. The
    flag FindThreads puts in `CMAKE_THREAD_LIBS_INIT` is split over one
    substitution per flag check, `CMAKE_THREAD_LIBS_INIT_<variable>`: the flag
    when that check passed, else empty. List them all in `autoconf_linkopts`.
    Windows threads and Solaris' `-lthread` are not covered.

    Args:
        prefer_pthread_flag: `THREADS_PREFER_PTHREAD_FLAG`: try `-pthread` before the libraries.
        copts: Compiler flags (`CMAKE_REQUIRED_FLAGS`, `CMAKE_REQUIRED_DEFINITIONS`).
        requires: Results that must be true for the checks to run; else they fail.

    Returns:
        A list of checks.
    """
    requires = requires or []
    result = _check_source_compiles(_PTHREAD_C_CXX_TEST_SOURCE, "CMAKE_HAVE_LIBC_PTHREAD", copts = copts, requires = requires)
    found = ["CMAKE_HAVE_LIBC_PTHREAD"]
    flags = []
    if prefer_pthread_flag:
        result += _check_source_compiles(
            _CHECK_FOR_PTHREADS,
            "THREADS_HAVE_PTHREAD_ARG",
            copts = (copts or []) + ["-pthread"],
            linkopts = ["-pthread"],
            requires = requires + ["!" + name for name in found],
        )
        found.append("THREADS_HAVE_PTHREAD_ARG")
        flags.append(("THREADS_HAVE_PTHREAD_ARG", "-pthread"))
    for library, variable in [("pthreads", "CMAKE_HAVE_PTHREADS_CREATE"), ("pthread", "CMAKE_HAVE_PTHREAD_CREATE")]:
        result += _check_library_exists(
            library,
            "pthread_create",
            "",
            variable,
            copts = copts,
            requires = requires + ["!" + name for name in found],
        )
        found.append(variable)
        flags.append((variable, "-l" + library))
    condition = " || ".join(found)
    result.append(checks.AC_DEFINE("CMAKE_USE_PTHREADS_INIT", condition = condition, if_false = None))
    result.append(checks.AC_DEFINE("Threads_FOUND", condition = condition, if_false = None))
    for variable, flag in flags:
        result.append(checks.AC_SUBST("CMAKE_THREAD_LIBS_INIT_" + variable, condition = variable, if_true = flag, if_false = ""))
    return result

cmake_checks = struct(
    check_c_source_compiles = _check_source_compiles,
    check_cxx_source_compiles = _check_cxx_source_compiles,
    check_cxx_symbol_exists = _check_cxx_symbol_exists,
    check_function_exists = _check_function_exists,
    check_include_file = _check_include_file,
    check_include_file_cxx = _check_include_file_cxx,
    check_include_files = _check_include_files,
    check_library_exists = _check_library_exists,
    check_struct_has_member = _check_struct_has_member,
    check_symbol_exists = _check_symbol_exists,
    check_type_size = _check_type_size,
    check_variable_exists = _check_variable_exists,
    find_threads = _find_threads,
    test_big_endian = _test_big_endian,
)
