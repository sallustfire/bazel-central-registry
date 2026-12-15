// Renders a CMake configure_file() template from rules_cc_autoconf results.

#include <exception>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

#include "autoconf/private/cmake/configure.h"
#include "autoconf/private/cmake/variables.h"

namespace {

constexpr char kUsage[] =
    "Usage: cmake_configure_file --manifest <json> --template <in> "
    "--output <out> [--at-only] [--escape-quotes]\n";

}  // namespace

int main(int argc, char* argv[]) {
    std::filesystem::path manifest;
    std::filesystem::path template_path;
    std::filesystem::path output;
    rules_cc_autoconf::CMakeConfigureOptions options;
    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        bool has_value = i + 1 < argc;
        if (arg == "--manifest" && has_value) {
            manifest = argv[++i];
        } else if (arg == "--template" && has_value) {
            template_path = argv[++i];
        } else if (arg == "--output" && has_value) {
            output = argv[++i];
        } else if (arg == "--at-only") {
            options.at_only = true;
        } else if (arg == "--escape-quotes") {
            options.escape_quotes = true;
        } else {
            std::cerr << "Error: unknown or incomplete argument: " << arg
                      << "\n"
                      << kUsage;
            return 1;
        }
    }
    if (manifest.empty() || template_path.empty() || output.empty()) {
        std::cerr << kUsage;
        return 1;
    }

    try {
        std::ifstream in(template_path, std::ios::in | std::ios::binary);
        if (!in.is_open()) {
            throw std::runtime_error("cannot open " + template_path.string());
        }
        std::stringstream content;
        content << in.rdbuf();
        std::string rendered = rules_cc_autoconf::cmake_configure(
            content.str(), rules_cc_autoconf::load_cmake_variables(manifest),
            options, template_path.generic_string());
        std::ofstream out(output, std::ios::out | std::ios::binary);
        if (!out.is_open()) {
            throw std::runtime_error("cannot write " + output.string());
        }
        out << rendered;
    } catch (const std::exception& error) {
        std::cerr << "Error: " << error.what() << std::endl;
        return 1;
    }
    return 0;
}
