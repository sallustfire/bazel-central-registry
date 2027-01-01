// Unit tests for the CMake value of a rules_cc_autoconf result file.

#include "autoconf/private/cmake/variables.h"

#include <iostream>
#include <optional>
#include <stdexcept>
#include <string>

using rules_cc_autoconf::cmake_value_of_result;

namespace {

int failures = 0;

std::string show(const std::optional<std::string>& value) {
    return value ? "'" + *value + "'" : "unset";
}

void expect(const std::string& what, const std::string& result_json,
            bool is_define, bool unquote, const std::string& want) {
    std::string got =
        show(cmake_value_of_result(result_json, is_define, unquote));
    if (got == want) {
        std::cout << "  " << what << "... PASSED" << std::endl;
    } else {
        std::cout << "  " << what << "... FAILED: got " << got << ", want "
                  << want << std::endl;
        ++failures;
    }
}

void expect_define(const std::string& what, const std::string& result_json,
                   const std::string& want) {
    expect(what, result_json, true, false, want);
}

}  // namespace

int main() {
    std::cout << "defines" << std::endl;
    expect_define("passed probe",
                  R"({"success": true, "type": "link", "value": "1"})", "'1'");
    expect_define("failed probe is unset, whatever its value",
                  R"({"success": false, "type": "link", "value": "0"})",
                  "unset");
    expect_define("failed probe with an empty value",
                  R"({"success": false, "type": "compile", "value": ""})",
                  "unset");
    expect_define("passed probe with an empty value is unset",
                  R"({"success": true, "type": "compile", "value": ""})",
                  "unset");
    expect_define("size", R"({"success": true, "type": "sizeof", "value": 8})",
                  "'8'");
    expect_define("failed size",
                  R"({"success": false, "type": "sizeof", "value": "0"})",
                  "unset");
    expect_define("AC_DEFINE string",
                  R"({"success": true, "type": "define", "value": "/usr/lib"})",
                  "'/usr/lib'");
    expect_define("AC_DEFINE number",
                  R"({"success": true, "type": "define", "value": 0})", "'0'");
    expect_define("AC_DEFINE boolean",
                  R"({"success": true, "type": "define", "value": true})",
                  "'true'");
    expect_define("AC_DEFINE empty value is set and empty",
                  R"({"success": true, "type": "define", "value": ""})", "''");
    expect_define("AC_DEFINE with no value is set and empty",
                  R"({"success": true, "type": "define", "value": null})",
                  "''");
    expect_define("AC_DEFINE whose condition chose None is unset",
                  R"({"success": false, "type": "define", "value": null})",
                  "unset");
    expect_define("AC_DEFINE whose condition chose if_false keeps it",
                  R"({"success": false, "type": "define", "value": "FALSE"})",
                  "'FALSE'");
    expect_define("a declaration check keeps its failed value",
                  R"({"success": false, "type": "decl", "value": "0"})", "'0'");
    expect_define("encode_result keeps a string's quotes, as autoconf_hdr",
                  R"({"success": true, "value": "\"hello\""})", "'\"hello\"'");
    expect_define("quotes are content", R"({"success": true, "value": "a\"b"})",
                  "'a\"b'");
    expect("AC_DEFINE_UNQUOTED drops the outer quotes",
           R"({"success": true, "type": "define", "value": "\"x y\""})", true,
           true, "'x y'");

    std::cout << "substitutions" << std::endl;
    expect("failed probe keeps its value",
           R"({"success": false, "type": "compile", "value": "0"})", false,
           false, "'0'");
    expect("no value is empty",
           R"({"success": true, "type": "define", "value": null})", false,
           false, "''");
    expect("string", R"({"success": true, "type": "define", "value": "x"})",
           false, false, "'x'");
    expect("a C string literal keeps its quotes",
           R"({"success": true, "value": "\"pkg\""})", false, false,
           "'\"pkg\"'");
    expect("unquoted", R"({"success": true, "value": "\"pkg\""})", false, true,
           "'pkg'");

    std::cout << "malformed" << std::endl;
    for (const char* bad :
         {R"({"value": "1"})", R"([])", R"({"success": 1})"}) {
        try {
            cmake_value_of_result(bad, true, false);
            std::cout << "  " << bad << "... FAILED: accepted" << std::endl;
            ++failures;
        } catch (const std::exception&) {
            std::cout << "  " << bad << "... PASSED" << std::endl;
        }
    }

    if (failures != 0) {
        std::cout << failures << " FAILED" << std::endl;
        return 1;
    }
    std::cout << "all PASSED" << std::endl;
    return 0;
}
