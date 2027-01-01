#pragma once

#include <filesystem>
#include <map>
#include <optional>
#include <string>

namespace rules_cc_autoconf {

/**
 * @brief The CMake value of one result file of a rules_cc_autoconf check.
 *
 * A define has the value `autoconf_hdr` writes after its name in config.h,
 * and is unset where `autoconf_hdr` writes `#undef`: so a failed probe is
 * unset, as a failed CMake check is empty. A substitution has the value
 * `autoconf_hdr` writes for `@NAME@` in its `subst` mode.
 *
 * @param result_json The result file's content: `{"success", "value"}`, and
 * `"type"` when the checker wrote it.
 * @param is_define Whether the result is a define (else a substitution).
 * @param unquote Whether to drop the outer quotes of a C string literal, as
 * `AC_DEFINE_UNQUOTED` drops them.
 * @return The value, or nullopt for an unset variable.
 * @throws std::runtime_error if the content is not a result.
 */
std::optional<std::string> cmake_value_of_result(const std::string& result_json,
                                                 bool is_define, bool unquote);

/**
 * @brief Load every variable a manifest names.
 *
 * The manifest maps each variable name to `{"path": <result file>,
 * "define": <bool>, "unquote": <bool>}`.
 *
 * @return Each set variable's value.
 * @throws std::runtime_error if a file is missing or malformed.
 */
std::map<std::string, std::string> load_cmake_variables(
    const std::filesystem::path& manifest_path);

}  // namespace rules_cc_autoconf
