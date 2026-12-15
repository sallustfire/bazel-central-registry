#include "autoconf/private/cmake/variables.h"

#include <fstream>
#include <sstream>
#include <stdexcept>

#include "nlohmann/json.hpp"

namespace rules_cc_autoconf {

namespace {

// The result-file reading of rules_cc_autoconf 0.28.0 to 0.39.0, kept
// literal so a value renders here exactly as autoconf_hdr renders it:
// CheckResult::from_json (autoconf/private/checker/check_result.cc) and
// SourceGenerator::format_value_for_define and format_value_for_subst
// (autoconf/private/resolver/source_generator.cc).

struct Result {
    bool success = false;
    std::optional<std::string> value;
    std::string type = "define";
};

Result parse_result(const std::string& content) {
    nlohmann::json json = nlohmann::json::parse(content);
    if (!json.is_object() || !json.contains("success") ||
        !json["success"].is_boolean()) {
        throw std::runtime_error("not a rules_cc_autoconf result: " + content);
    }
    Result result;
    result.success = json["success"].get<bool>();
    bool has_legacy_has_value =
        json.contains("has_value") && json["has_value"].is_boolean();
    bool legacy_has_value =
        has_legacy_has_value && json["has_value"].get<bool>();
    if (json.contains("value")) {
        const nlohmann::json& value = json["value"];
        if (value.is_null()) {
            if (legacy_has_value) {
                result.value = "";
            }
        } else if (value.is_string()) {
            std::string text = value.get<std::string>();
            if (text.empty()) {
                if (!has_legacy_has_value || legacy_has_value) {
                    result.value = "";
                }
            } else {
                result.value = value.dump();
            }
        } else {
            result.value = value.dump();
        }
    }
    if (json.contains("type") && json["type"].is_string()) {
        result.type = json["type"].get<std::string>();
    }
    return result;
}

std::string format_for_define(const std::string& value, bool unquote) {
    if (value.empty()) {
        return "";
    }
    nlohmann::json parsed;
    try {
        parsed = nlohmann::json::parse(value);
    } catch (const nlohmann::json::parse_error&) {
        return value;
    }
    if (parsed.is_number()) {
        return parsed.dump();
    }
    if (parsed.is_boolean()) {
        return parsed.get<bool>() ? "true" : "false";
    }
    if (parsed.is_string()) {
        std::string text = parsed.get<std::string>();
        if (unquote && text.size() >= 2 && text.front() == '"' &&
            text.back() == '"') {
            return text.substr(1, text.size() - 2);
        }
        return text;
    }
    if (parsed.is_null()) {
        return "";
    }
    return parsed.dump();
}

std::string format_for_subst(const std::string& value) {
    if (value.empty()) {
        return "";
    }
    nlohmann::json parsed;
    try {
        parsed = nlohmann::json::parse(value);
    } catch (const nlohmann::json::parse_error&) {
        return value;
    }
    if (parsed.is_string()) {
        return parsed.get<std::string>();
    }
    if (parsed.is_null()) {
        return "";
    }
    return parsed.dump();
}

std::string read_file(const std::filesystem::path& path) {
    std::ifstream file(path, std::ios::in | std::ios::binary);
    if (!file.is_open()) {
        throw std::runtime_error("cannot open " + path.string());
    }
    std::stringstream buffer;
    buffer << file.rdbuf();
    return buffer.str();
}

}  // namespace

std::optional<std::string> cmake_value_of_result(const std::string& result_json,
                                                 bool is_define, bool unquote) {
    Result result = parse_result(result_json);
    if (!is_define) {
        std::string text = format_for_subst(result.value.value_or(""));
        if (unquote && text.size() >= 2 && text.front() == '"' &&
            text.back() == '"') {
            return text.substr(1, text.size() - 2);
        }
        return text;
    }
    // SourceGenerator::process_defines_replacement: AC_DEFINE and
    // AC_CHECK_DECL write a value even when they fail (`if_false`); every
    // other check is defined only when it succeeded with a value.
    bool defined = (result.type == "define" || result.type == "decl")
                       ? result.success || result.value.has_value()
                       : result.success && result.value.has_value() &&
                             !result.value->empty();
    if (!defined) {
        return std::nullopt;
    }
    return format_for_define(result.value.value_or(""), unquote);
}

std::map<std::string, std::string> load_cmake_variables(
    const std::filesystem::path& manifest_path) {
    nlohmann::json manifest = nlohmann::json::parse(read_file(manifest_path));
    if (!manifest.is_object()) {
        throw std::runtime_error("manifest is not a JSON object: " +
                                 manifest_path.string());
    }
    std::map<std::string, std::string> variables;
    for (const auto& [name, entry] : manifest.items()) {
        if (!entry.is_object() || !entry.contains("path")) {
            throw std::runtime_error("manifest entry '" + name +
                                     "' has no path");
        }
        std::filesystem::path path = entry["path"].get<std::string>();
        std::optional<std::string> value;
        try {
            value = cmake_value_of_result(read_file(path),
                                          entry.value("define", true),
                                          entry.value("unquote", false));
        } catch (const std::exception& error) {
            throw std::runtime_error("variable '" + name + "' (" +
                                     path.string() + "): " + error.what());
        }
        if (value) {
            variables[name] = *value;
        }
    }
    return variables;
}

}  // namespace rules_cc_autoconf
