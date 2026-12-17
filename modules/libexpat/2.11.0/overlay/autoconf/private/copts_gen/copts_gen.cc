// Writes the response file of compile flags that autoconf check results
// select, for //autoconf:autoconf_copts.bzl, a copy of the flag half of
// rules_cc_autoconf's autoconf_copts.
//
// Usage:
//   copts_gen --dep NAME=path/to/result.json ...
//             --copt FLAG CONDITION ...
//             --dialect gnu|windows|msvc
//             --output flags.txt
//             [--header flags.h]
//
// Each --copt's FLAG goes into the output, one per line and quoted for the
// dialect, when its CONDITION holds. A CONDITION is a result name, true when
// the check succeeded with a value other than empty, "0" or "false", or
// "!NAME" for its opposite. Under the msvc dialect (cl.exe) no flag can be
// applied, so a flag whose condition holds is an error that names it.
//
// --header also writes the output's lines, as C comments, to a header the
// compile force-includes: a compiler names that header in its dependency
// output, never the response file, so the header is what keeps the flags in
// Bazel's cache key for each compile that reads them.

#include <cstddef>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include <nlohmann/json.hpp>

namespace {

struct Result {
    bool success = false;
    std::string value;
};

struct Copt {
    std::string flag;
    std::string condition;
};

// A checker result file: { "success": bool, "value": ..., ... }. A string
// value may itself hold a JSON string, quotes included ("\"yes\""), which
// stands for the string inside.
Result load_result(const std::string& path) {
    std::ifstream file(path.c_str(), std::ios::in | std::ios::binary);
    if (!file.is_open()) {
        throw std::runtime_error("cannot open result file " + path);
    }
    nlohmann::json json;
    file >> json;
    Result result;
    if (!json.is_object()) return result;
    nlohmann::json::const_iterator success = json.find("success");
    result.success = success != json.end() && success->is_boolean() &&
                     success->get<bool>();
    nlohmann::json::const_iterator value = json.find("value");
    if (value != json.end() && !value->is_null()) {
        result.value =
            value->is_string() ? value->get<std::string>() : value->dump();
    }
    const std::string& v = result.value;
    if (v.size() >= 2 && v[0] == '"' && v[v.size() - 1] == '"') {
        result.value = nlohmann::json::parse(v).get<std::string>();
    }
    return result;
}

bool holds(const Copt& copt, const std::map<std::string, Result>& results) {
    std::string name = copt.condition;
    bool negate = false;
    if (!name.empty() && name[0] == '!') {
        negate = true;
        name = name.substr(1);
    }
    std::map<std::string, Result>::const_iterator it = results.find(name);
    if (it == results.end()) {
        throw std::runtime_error("no result for '" + name +
                                 "' (in the condition of '" + copt.flag +
                                 "')");
    }
    const Result& r = it->second;
    const bool truthy = r.success && !r.value.empty() && r.value != "0" &&
                        r.value != "false";
    return truthy != negate;
}

// libiberty's buildargv (GCC) and LLVM's GNU tokenizer: a backslash takes
// the next character literally, inside quotes or out.
std::string quote_gnu(const std::string& arg) {
    if (arg.empty()) return "''";
    std::string out;
    for (std::size_t i = 0; i < arg.size(); ++i) {
        const char c = arg[i];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '"' ||
            c == '\'' || c == '\\') {
            out += '\\';
        }
        out += c;
    }
    return out;
}

// The Windows command-line rules LLVM follows in cl mode: double quotes
// group, and backslashes are literal except before a double quote, where
// 2n backslashes stand for n and 2n+1 for n and a quote.
std::string quote_windows(const std::string& arg) {
    std::string out = "\"";
    std::size_t backslashes = 0;
    for (std::size_t i = 0; i < arg.size(); ++i) {
        const char c = arg[i];
        if (c == '\\') {
            ++backslashes;
            continue;
        }
        out.append(c == '"' ? backslashes * 2 + 1 : backslashes, '\\');
        backslashes = 0;
        out += c;
    }
    out.append(backslashes * 2, '\\');
    out += '"';
    return out;
}

std::string quote(const std::string& arg, const std::string& dialect) {
    if (!arg.empty() &&
        arg.find_first_of(" \t\n\r\"'\\") == std::string::npos) {
        return arg;
    }
    return dialect == "windows" ? quote_windows(arg) : quote_gnu(arg);
}

// One line's text as it may stand inside a C comment: a backslash, a byte
// outside printable ASCII, and the '*' or '/' that would close the comment or
// open one ('*' + '/', '/' + '*') are escaped with a backslash (\xHH for a
// byte), so two different lines give two different comments and GCC's and
// Clang's -Wcomment find nothing to warn about.
std::string comment_text(const std::string& line) {
    static const char kHex[] = "0123456789abcdef";
    std::string out;
    char previous = '\0';
    for (std::size_t i = 0; i < line.size(); ++i) {
        const char c = line[i];
        const unsigned char byte = static_cast<unsigned char>(c);
        if (c == '\\') {
            out += "\\\\";
        } else if (byte < 0x20 || byte >= 0x7f) {
            out += "\\x";
            out += kHex[byte >> 4];
            out += kHex[byte & 0xf];
        } else if ((c == '/' && previous == '*') ||
                   (c == '*' && previous == '/')) {
            out += '\\';
            out += c;
        } else {
            out += c;
        }
        previous = c;
    }
    return out;
}

// The header that stands for the response file in Bazel's cache key: its
// lines, one C comment each, so it declares nothing.
std::string flags_header(const std::vector<std::string>& lines) {
    std::string out =
        "/* Generated by autoconf_copts: the lines of the response file the\n"
        " * compile reads its flags from.  A compiler never names a response\n"
        " * file in its dependency output, so Bazel would drop that file from\n"
        " * the compile's cache key; it keeps this header, which the compile\n"
        " * force-includes, so a change of flags runs the compile again. */\n";
    for (std::size_t i = 0; i < lines.size(); ++i) {
        out += "/* " + comment_text(lines[i]) + " */\n";
    }
    return out;
}

int run(int argc, char* argv[]) {
    std::map<std::string, std::string> deps;
    std::vector<Copt> copts;
    std::string dialect;
    std::string output;
    std::string header;
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--dep" && i + 1 < argc) {
            const std::string value = argv[++i];
            const std::size_t eq = value.find('=');
            if (eq == std::string::npos || eq == 0 || eq + 1 >= value.size()) {
                std::cerr << "Error: --dep must be NAME=PATH, got: " << value
                          << "\n";
                return 1;
            }
            deps[value.substr(0, eq)] = value.substr(eq + 1);
        } else if (arg == "--copt" && i + 2 < argc) {
            Copt copt;
            copt.flag = argv[++i];
            copt.condition = argv[++i];
            copts.push_back(copt);
        } else if (arg == "--dialect" && i + 1 < argc) {
            dialect = argv[++i];
        } else if (arg == "--output" && i + 1 < argc) {
            output = argv[++i];
        } else if (arg == "--header" && i + 1 < argc) {
            header = argv[++i];
        } else {
            std::cerr << "Error: unknown or incomplete argument: " << arg
                      << "\n";
            return 1;
        }
    }
    if (output.empty() ||
        (dialect != "gnu" && dialect != "windows" && dialect != "msvc")) {
        std::cerr << "Error: --output and --dialect gnu|windows|msvc are "
                     "required\n";
        return 1;
    }

    std::vector<std::string> flags;
    try {
        std::map<std::string, Result> results;
        for (std::map<std::string, std::string>::const_iterator it =
                 deps.begin();
             it != deps.end(); ++it) {
            results[it->first] = load_result(it->second);
        }
        for (std::size_t i = 0; i < copts.size(); ++i) {
            if (!holds(copts[i], results)) continue;
            bool seen = false;
            for (std::size_t j = 0; j < flags.size(); ++j) {
                seen = seen || flags[j] == copts[i].flag;
            }
            if (!seen) flags.push_back(copts[i].flag);
        }
    } catch (const std::exception& e) {
        std::cerr << "Error: " << e.what() << "\n";
        return 1;
    }

    if (dialect == "msvc" && !flags.empty()) {
        std::cerr << "Error: autoconf_copts cannot apply flags under cl.exe: "
                     "Bazel's MSVC toolchain passes each compile through its "
                     "own parameter file, and cl.exe does not read a response "
                     "file named inside another. These flags' conditions "
                     "hold here:";
        for (std::size_t i = 0; i < flags.size(); ++i) {
            std::cerr << " " << flags[i];
        }
        std::cerr << "\nGive MSVC flags with a select() on "
                     "@rules_cc//cc/compiler:msvc-cl instead.\n";
        return 1;
    }

    std::vector<std::string> lines;
    for (std::size_t i = 0; i < flags.size(); ++i) {
        lines.push_back(quote(flags[i], dialect));
    }

    // Binary: the same bytes on every host, one flag per LF-ended line.
    std::ofstream out(output.c_str(), std::ios::out | std::ios::binary);
    if (!out.is_open()) {
        std::cerr << "Error: cannot open " << output << "\n";
        return 1;
    }
    for (std::size_t i = 0; i < lines.size(); ++i) {
        out << lines[i] << "\n";
    }
    if (!out.good()) return 1;

    if (!header.empty()) {
        std::ofstream header_out(header.c_str(),
                                 std::ios::out | std::ios::binary);
        if (!header_out.is_open()) {
            std::cerr << "Error: cannot open " << header << "\n";
            return 1;
        }
        header_out << flags_header(lines);
        if (!header_out.good()) return 1;
    }
    return 0;
}

}  // namespace

int main(int argc, char* argv[]) { return run(argc, argv); }
