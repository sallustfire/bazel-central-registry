#include "autoconf/private/cmake/configure.h"

#include <algorithm>
#include <cctype>
#include <cstring>
#include <optional>
#include <vector>

namespace rules_cc_autoconf {

namespace {

bool equals_ignore_case(std::string_view value, std::string_view upper) {
    if (value.size() != upper.size()) {
        return false;
    }
    for (size_t i = 0; i < value.size(); ++i) {
        if (std::toupper(static_cast<unsigned char>(value[i])) != upper[i]) {
            return false;
        }
    }
    return true;
}

bool is_blank(char c) { return c == ' ' || c == '\t'; }

bool is_name_char(char c) {
    return std::isalnum(static_cast<unsigned char>(c)) || c == '_';
}

/// Characters of a variable name in `@VAR@` and `${VAR}`.
constexpr char kVariableNameChars[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/_.+-";

bool is_variable_name_char(char c) {
    return c != '\0' && std::strchr(kVariableNameChars, c) != nullptr;
}

/**
 * @brief A `#<indent><keyword>[ \t]+NAME` match, as CMake's
 * `#([ \t]*)cmakedefine[ \t]+([A-Za-z_0-9]*)` regular expression finds it:
 * anywhere in the line, leftmost first, with a NAME that may be empty.
 */
struct DefineMatch {
    std::string indentation;
    std::string name;
};

std::optional<DefineMatch> find_define(std::string_view line,
                                       std::string_view keyword) {
    for (size_t hash = line.find('#'); hash != std::string_view::npos;
         hash = line.find('#', hash + 1)) {
        size_t i = hash + 1;
        while (i < line.size() && is_blank(line[i])) {
            ++i;
        }
        size_t indentation_end = i;
        if (line.substr(i, keyword.size()) != keyword) {
            continue;
        }
        i += keyword.size();
        if (i >= line.size() || !is_blank(line[i])) {
            continue;
        }
        while (i < line.size() && is_blank(line[i])) {
            ++i;
        }
        size_t name_start = i;
        while (i < line.size() && is_name_char(line[i])) {
            ++i;
        }
        return DefineMatch{
            std::string(line.substr(hash + 1, indentation_end - hash - 1)),
            std::string(line.substr(name_start, i - name_start))};
    }
    return std::nullopt;
}

/// cmSystemTools::ReplaceString: every occurrence, left to right.
std::string replace_all(std::string_view text, std::string_view from,
                        std::string_view to) {
    std::string out;
    size_t start = 0;
    for (size_t pos = text.find(from); pos != std::string_view::npos;
         pos = text.find(from, start)) {
        out.append(text.substr(start, pos - start));
        out.append(to);
        start = pos + from.size();
    }
    out.append(text.substr(start));
    return out;
}

const std::string* lookup(const std::map<std::string, std::string>& variables,
                          const std::string& name) {
    std::map<std::string, std::string>::const_iterator it =
        variables.find(name);
    return it == variables.end() ? nullptr : &it->second;
}

std::string escape_quotes(const std::string& value) {
    return replace_all(value, "\"", "\\\"");
}

/**
 * @brief The `#cmakedefine` and `#cmakedefine01` step of
 * cmMakefile::ConfigureString for one line.
 */
std::string replace_cmakedefine(
    const std::string& line,
    const std::map<std::string, std::string>& variables) {
    if (std::optional<DefineMatch> match = find_define(line, "cmakedefine")) {
        const std::string* value = lookup(variables, match->name);
        if (value == nullptr || cmake_is_off(*value)) {
            return "/* #undef " + match->name + " */";
        }
        return replace_all(line, "#" + match->indentation + "cmakedefine",
                           "#" + match->indentation + "define");
    }
    if (std::optional<DefineMatch> match = find_define(line, "cmakedefine01")) {
        const std::string* value = lookup(variables, match->name);
        bool on = value != nullptr && !cmake_is_off(*value);
        return replace_all(line, "#" + match->indentation + "cmakedefine01",
                           "#" + match->indentation + "define") +
               (on ? " 1" : " 0");
    }
    return line;
}

/**
 * @brief cmMakefile::ExpandVariablesInStringNew for one line, as
 * configure_file() calls it: no backslash escapes, `@VAR@` always replaced.
 */
std::string expand_variables(
    const std::string& line,
    const std::map<std::string, std::string>& variables,
    const CMakeConfigureOptions& options) {
    enum class Domain { kNormal, kEnvironment, kCache };
    struct Open {
        size_t loc;
        Domain domain;
    };

    std::string result;
    std::vector<Open> open;
    const char* text = line.c_str();
    size_t last = 0;
    for (size_t in = 0; in < line.size(); ++in) {
        char c = text[in];
        if (c == '}' && !open.empty()) {
            Open var = open.back();
            open.pop_back();
            result.append(text + last, in - last);
            std::string name = result.substr(var.loc);
            if (var.domain == Domain::kEnvironment) {
                throw CMakeConfigureError(
                    "$ENV{" + name +
                    "} is not supported: a Bazel action does not read the "
                    "environment");
            }
            if (var.domain == Domain::kCache) {
                throw CMakeConfigureError(
                    "$CACHE{" + name +
                    "} is not supported: a Bazel build has no CMake cache");
            }
            const std::string* value = lookup(variables, name);
            std::string replacement;
            if (value != nullptr) {
                replacement =
                    options.escape_quotes ? escape_quotes(*value) : *value;
            }
            result.replace(var.loc, std::string::npos, replacement);
            last = in + 1;
            continue;
        }
        if (c == '$' && !options.at_only) {
            char next = text[in + 1];
            std::optional<size_t> start;
            Domain domain = Domain::kNormal;
            if (next == '{') {
                start = in + 2;
            } else if (next == '<' || next == '\0') {
                // A generator expression or a trailing `$`: literal.
            } else if (std::strncmp(text + in + 1, "ENV{", 4) == 0) {
                start = in + 5;
                domain = Domain::kEnvironment;
            } else if (std::strncmp(text + in + 1, "CACHE{", 6) == 0) {
                start = in + 7;
                domain = Domain::kCache;
            } else {
                size_t end = in + 1;
                while (is_variable_name_char(text[end])) {
                    ++end;
                }
                if (end > in + 1 && text[end] == '{') {
                    throw CMakeConfigureError(
                        "Syntax $" + line.substr(in + 1, end - in) +
                        "{} is not supported.  Only ${}, $ENV{}, and $CACHE{} "
                        "are allowed.");
                }
            }
            if (start) {
                result.append(text + last, in - last);
                last = *start;
                in = *start - 1;
                open.push_back(Open{result.size(), domain});
            }
            continue;
        }
        if (c == '@') {
            const char* next_at = std::strchr(text + in + 1, '@');
            if (next_at != nullptr && next_at != text + in + 1 &&
                next_at == text + in + 1 +
                               std::strspn(text + in + 1, kVariableNameChars)) {
                std::string name(text + in + 1, next_at);
                const std::string* value = lookup(variables, name);
                std::string replacement = value != nullptr ? *value : "";
                if (options.escape_quotes) {
                    replacement = escape_quotes(replacement);
                }
                result.append(text + last, in - last);
                result.append(replacement);
                in = static_cast<size_t>(next_at - text);
                last = in + 1;
                continue;
            }
        }
        if (!open.empty() && !is_variable_name_char(c)) {
            result.append(text + last, in - last);
            throw CMakeConfigureError(std::string("Invalid character ('") + c +
                                      "') in a variable name: '" +
                                      result.substr(open.back().loc) + "'");
        }
    }
    if (!open.empty()) {
        throw CMakeConfigureError(
            "There is an unterminated variable reference.");
    }
    result.append(text + last);
    return result;
}

}  // namespace

bool cmake_is_off(std::string_view value) {
    switch (value.size()) {
        case 0:
            return true;
        case 1:
            return value[0] == '0' || value[0] == 'n' || value[0] == 'N';
        case 2:
            return equals_ignore_case(value, "NO");
        case 3:
            return equals_ignore_case(value, "OFF");
        case 5:
            return equals_ignore_case(value, "FALSE");
        case 6:
            return equals_ignore_case(value, "IGNORE");
        default:
            break;
    }
    constexpr std::string_view kNotFound = "NOTFOUND";
    constexpr std::string_view kDashNotFound = "-NOTFOUND";
    return value == kNotFound ||
           (value.size() >= kDashNotFound.size() &&
            value.substr(value.size() - kDashNotFound.size()) == kDashNotFound);
}

std::string cmake_configure(std::string_view input,
                            const std::map<std::string, std::string>& variables,
                            const CMakeConfigureOptions& options,
                            std::string_view source_name) {
    std::string output;
    output.reserve(input.size());
    size_t start = 0;
    size_t line_number = 0;
    while (start < input.size()) {
        size_t end = input.find('\n', start);
        if (end == std::string_view::npos) {
            end = input.size();
        }
        ++line_number;
        std::string line(input.substr(start, end - start));
        if (!line.empty() && line.back() == '\r') {
            line.pop_back();
        }
        // CMake handles the line as a C string: a NUL ends it.
        line.resize(std::min(line.size(), line.find('\0')));
        try {
            output += expand_variables(replace_cmakedefine(line, variables),
                                       variables, options);
        } catch (const CMakeConfigureError& error) {
            throw CMakeConfigureError(std::string(source_name) + ":" +
                                      std::to_string(line_number) + ": " +
                                      error.what() + "\n  in: " + line);
        }
        output += '\n';
        start = end + 1;
    }
    return output;
}

}  // namespace rules_cc_autoconf
