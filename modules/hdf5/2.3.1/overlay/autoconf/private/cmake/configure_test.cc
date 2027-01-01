// Unit tests for cmake_configure. Every expected output below is what CMake
// 3.28.3's configure_file() wrote for the same template and variables, with
// `cmake_minimum_required(VERSION 3.26)` in force.

#include "autoconf/private/cmake/configure.h"

#include <iostream>
#include <map>
#include <string>

using rules_cc_autoconf::cmake_configure;
using rules_cc_autoconf::cmake_is_off;
using rules_cc_autoconf::CMakeConfigureError;
using rules_cc_autoconf::CMakeConfigureOptions;

namespace {

int failures = 0;

void expect_eq(const std::string& what, const std::string& got,
               const std::string& want) {
    if (got == want) {
        std::cout << "  " << what << "... PASSED" << std::endl;
    } else {
        std::cout << "  " << what << "... FAILED\n--- got ---\n"
                  << got << "\n--- want ---\n"
                  << want << std::endl;
        ++failures;
    }
}

const std::map<std::string, std::string> kVariables = {
    {"ON1", "1"},
    {"OFF1", "0"},
    {"SUF", "1"},
    {"EMPTY", ""},
    {"QUOTED", "a \"q\" b\\c"},
    {"1.2+3/4-5_", "dotted"},
    {"AT", "@ON1@"},
    {"DOLLAR", "${ON1}"},
};

std::string render(const std::string& input, bool at_only = false,
                   bool escape_quotes = false) {
    CMakeConfigureOptions options;
    options.at_only = at_only;
    options.escape_quotes = escape_quotes;
    return cmake_configure(input, kVariables, options);
}

void expect_error(const std::string& what, const std::string& input,
                  const std::string& message_part, bool at_only = false) {
    try {
        std::string got = render(input, at_only);
        std::cout << "  " << what << "... FAILED: no error, rendered:\n"
                  << got << std::endl;
        ++failures;
    } catch (const CMakeConfigureError& error) {
        expect_eq(
            what,
            std::string(error.what()).find(message_part) != std::string::npos
                ? message_part
                : error.what(),
            message_part);
    }
}

}  // namespace

int main() {
    std::cout << "cmake_is_off" << std::endl;
    for (const char* off :
         {"", "0", "OFF", "off", "NO", "no", "FALSE", "False", "N", "n",
          "IGNORE", "ignore", "NOTFOUND", "X-NOTFOUND", "-NOTFOUND"}) {
        expect_eq(std::string("off: '") + off + "'",
                  cmake_is_off(off) ? "off" : "on", "off");
    }
    for (const char* on :
         {"notfound", "x-notfound", " ", "00", "0.0", "Y", "YES", "TRUE", "ON",
          "1", "2", "-1", "abc", "NOTFOUND-", "FOO-NOTFOUND ", "OFF ", "NOO"}) {
        expect_eq(std::string("on: '") + on + "'",
                  cmake_is_off(on) ? "off" : "on", "on");
    }

    std::cout << "#cmakedefine" << std::endl;
    expect_eq("true variable keeps the line",
              render("#cmakedefine ON1 @ON1@\n"), "#define ON1 1\n");
    expect_eq("indentation is kept, and only its own spelling is replaced",
              render("  #  cmakedefine ON1 trailing stuff #cmakedefine x\n"),
              "  #  define ON1 trailing stuff #cmakedefine x\n");
    expect_eq("every same-spelled occurrence is replaced",
              render("#cmakedefine ON1 #cmakedefine #cmakedefine01\n"),
              "#define ON1 #define #define01\n");
    expect_eq("false variable becomes a whole-line #undef",
              render("\t# cmakedefine OFF1 @OFF1@\n"), "/* #undef OFF1 */\n");
    expect_eq("empty variable is false", render("#cmakedefine EMPTY\n"),
              "/* #undef EMPTY */\n");
    expect_eq("unset variable is false, anywhere in the line",
              render("x #cmakedefine UNSET\n"), "/* #undef UNSET */\n");
    expect_eq("a match inside a comment counts",
              render("// #cmakedefine ON1 in comment\n"),
              "// #define ON1 in comment\n");
    expect_eq("no blank after the keyword: not a directive",
              render("#cmakedefine\n#cmakedefineX ON1\n"),
              "#cmakedefine\n#cmakedefineX ON1\n");
    expect_eq("a tab separates", render("#cmakedefine\tON1\n"),
              "#define\tON1\n");
    expect_eq("a name may be empty", render("#cmakedefine @ON1@\n"),
              "/* #undef  */\n");

    std::cout << "#cmakedefine01" << std::endl;
    expect_eq("true appends 1", render("#cmakedefine01 ON1\n"),
              "#define ON1 1\n");
    expect_eq("false appends 0 after the rest of the line",
              render("#cmakedefine01 OFF1 /* c */\n"),
              "#define OFF1 /* c */ 0\n");
    expect_eq("unset with tab and indentation",
              render("#  cmakedefine01\tUNSET\n"), "#  define\tUNSET 0\n");
    expect_eq("a #cmakedefine later in the line wins",
              render("#cmakedefine01 ON1 #cmakedefine OFF1\n"),
              "/* #undef OFF1 */\n");

    std::cout << "@VAR@" << std::endl;
    expect_eq(
        "only names of [A-Za-z0-9/_.+-] between two @",
        render("@ON1@@ON1@ @ON1 x@ON1@ @a b@ON1@ @@ @ON1-x@ @1.2+3/4-5_@\n"),
        "11 @ON1 x1 @a b1 @@  dotted\n");
    expect_eq("@ONLY replaces @VAR@ too", render("[@ON1@]\n", true), "[1]\n");
    expect_eq("a value is not expanded again", render("@AT@ @DOLLAR@\n"),
              "@ON1@ ${ON1}\n");
    expect_eq("an unset variable is empty", render("[@UNSET@]\n"), "[]\n");

    std::cout << "${VAR}" << std::endl;
    expect_eq("forms CMake leaves alone, nesting, and unset",
              render("${ON1}|${ON${SUF}}|$|$(|\\${ON1}|${}|$<X>|${OFF1}${ON1}|"
                     "${UNSET}|x$\n"),
              "1|1|$|$(|\\1||$<X>|01||x$\n");
    expect_eq("${} accepts the @VAR@ name characters",
              render("${1.2+3/4-5_}\n"), "dotted\n");
    expect_eq("a $ inside ${} is part of the name", render("[${a$b}]\n"),
              "[]\n");
    expect_eq("@ONLY leaves ${} and $ENV{} alone",
              render("${ON1} $ENV{PATH} $CACHE{X} $x{\n", true),
              "${ON1} $ENV{PATH} $CACHE{X} $x{\n");
    expect_eq("a value is not expanded again", render("${AT} ${DOLLAR}\n"),
              "@ON1@ ${ON1}\n");

    std::cout << "ESCAPE_QUOTES" << std::endl;
    expect_eq("off", render("@QUOTED@ ${QUOTED}\n"),
              "a \"q\" b\\c a \"q\" b\\c\n");
    expect_eq("on", render("@QUOTED@ ${QUOTED}\n", false, true),
              "a \\\"q\\\" b\\c a \\\"q\\\" b\\c\n");
    expect_eq("on, @ONLY", render("@QUOTED@ ${QUOTED}\n", true, true),
              "a \\\"q\\\" b\\c ${QUOTED}\n");
    expect_eq("template quotes are not escaped", render("\"x\"\n", false, true),
              "\"x\"\n");

    std::cout << "lines" << std::endl;
    expect_eq("empty template", render(""), "");
    expect_eq("last line gets a newline", render("a\nb"), "a\nb\n");
    expect_eq("one CR before LF is dropped", render("x\r\r\ny\rz\n"),
              "x\r\ny\rz\n");
    expect_eq("a CR at the end of the file is dropped", render("a\nb\r"),
              "a\nb\n");
    expect_eq("blank lines stay", render("\n\n"), "\n\n");
    expect_eq("CRLF directive", render("#cmakedefine ON1 @ON1@\r\n"),
              "#define ON1 1\n");
    const char nul_lines[] =
        "a @ON1@\0b @ON1@\n#cmakedefine ON1 x\0y\n"
        "#cmakedefine01 OFF1\0z\nc ${ON1}\0${\n\0lead\n";
    expect_eq("a NUL ends the line",
              render(std::string(nul_lines, sizeof(nul_lines) - 1)),
              "a 1\n#define ON1 x\n#define OFF1 0\nc 1\n\n");

    std::cout << "errors" << std::endl;
    expect_error("a blank in a name", "x ${a b} y",
                 "Invalid character (' ') in a variable name: 'a'");
    expect_error("unterminated with a blank", "x ${ON1 y",
                 "Invalid character (' ') in a variable name: 'ON1'");
    expect_error("unterminated at the end of the line", "x ${ON1\n",
                 "There is an unterminated variable reference.");
    expect_error("a colon in a name", "x ${a-b} ${a:b}",
                 "Invalid character (':') in a variable name: 'a'");
    expect_error("an @ that is no @VAR@ in a name", "${a@b}",
                 "Invalid character ('@') in a variable name: 'a'");
    expect_error("named braces", "x $foo{",
                 "Syntax $foo{{} is not supported.  Only ${}, $ENV{}, and "
                 "$CACHE{} are allowed.");
    expect_error("the line number is reported", "ok\nx $1{\n",
                 "<template>:2: Syntax $1{{} is not supported.");
    expect_error("the environment is not read", "$ENV{PATH}",
                 "$ENV{PATH} is not supported");
    expect_error("there is no cache", "$CACHE{ON1}",
                 "$CACHE{ON1} is not supported");

    if (failures != 0) {
        std::cout << failures << " FAILED" << std::endl;
        return 1;
    }
    std::cout << "all PASSED" << std::endl;
    return 0;
}
