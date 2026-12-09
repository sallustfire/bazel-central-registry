/* Fails when libcurl built for the exec configuration (flag_scope_tool, run by a
 * genrule) reports other settings than libcurl built for this test: a flag of the
 * module did not reach the exec configuration. */
#include <string.h>

#include "bazel/flag_scope_report.h"
#include "bazel/flag_scope_exec_report.h"

int main(void) {
    char report[4096];
    if(flag_scope_report(report, sizeof(report))) {
        fprintf(stderr, "curl_easy_init failed\n");
        return 1;
    }
    printf("target: %s\nexec:   %s\n", report, FLAG_SCOPE_EXEC_REPORT);
    if(strcmp(report, FLAG_SCOPE_EXEC_REPORT) != 0) {
        fprintf(stderr, "libcurl built for the exec configuration differs: a flag "
                        "did not reach it\n");
        return 1;
    }
    return 0;
}
