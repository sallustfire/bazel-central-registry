#pragma once

#include <map>
#include <stdexcept>
#include <string>
#include <string_view>

namespace rules_cc_autoconf {

/**
 * @brief The options of CMake's `configure_file()` that change its output.
 */
struct CMakeConfigureOptions {
    /** `@ONLY`: replace `@VAR@` but leave `${VAR}` as written. */
    bool at_only = false;

    /** `ESCAPE_QUOTES`: write each `"` of a substituted value as `\"`. */
    bool escape_quotes = false;
};

/**
 * @brief A template that CMake itself would refuse.
 *
 * CMake reports these as fatal errors (policies CMP0010 and CMP0053 NEW, as
 * every project with `cmake_minimum_required(VERSION 3.5)` or later has them).
 */
class CMakeConfigureError : public std::runtime_error {
   public:
    using std::runtime_error::runtime_error;
};

/**
 * @brief Whether CMake reads a value as false: `if()`'s constants and
 * `#cmakedefine`'s test.
 *
 * True for the empty string, `0`, `N`, `NO`, `OFF`, `FALSE` and `IGNORE` in
 * any case, `NOTFOUND`, and anything ending in `-NOTFOUND` (those two are
 * case-sensitive). Every other value, `00` and `0.0` included, is true.
 */
bool cmake_is_off(std::string_view value);

/**
 * @brief Render a template as CMake's `configure_file()` does.
 *
 * Each line is processed on its own. A `\r` before a line's `\n` is dropped
 * and every line, the last included, ends with `\n`. A line holding
 * `#cmakedefine NAME ...` becomes the line with `#define` for `cmakedefine`
 * when NAME is true, and an `#undef NAME` in a C comment otherwise;
 * `#cmakedefine01 NAME` becomes `#define NAME 1` or `#define NAME 0`. Then
 * `@VAR@` and, without `@ONLY`, `${VAR}` are replaced by their values, the
 * empty string for an unset variable.
 *
 * Unlike CMake, `$ENV{VAR}` and `$CACHE{VAR}` are errors: a Bazel action does
 * not read the environment, and a build has no CMake cache.
 *
 * @param input The template.
 * @param variables Each set variable's value; a name absent here is unset.
 * @param options `@ONLY` and `ESCAPE_QUOTES`.
 * @param source_name The template's name, for error messages.
 * @return The rendered file.
 * @throws CMakeConfigureError on a line CMake would reject.
 */
std::string cmake_configure(std::string_view input,
                            const std::map<std::string, std::string>& variables,
                            const CMakeConfigureOptions& options,
                            std::string_view source_name = "<template>");

}  // namespace rules_cc_autoconf
