/* Writes this build's flag_scope_report() as a C header that defines
 * FLAG_SCOPE_EXEC_REPORT, for flag_scope_test. */
#include "bazel/flag_scope_report.h"

int main(void) {
    char report[4096];
    const char *c;
    if(flag_scope_report(report, sizeof(report))) {
        fprintf(stderr, "curl_easy_init failed\n");
        return 1;
    }
    printf("#define FLAG_SCOPE_EXEC_REPORT \"");
    for(c = report; *c; c++) {
        if(*c == '\\' || *c == '"') {
            printf("\\%c", *c);
        }
        else if(*c >= 0x20 && *c < 0x7f) {
            putchar(*c);
        }
        else {
            printf("\\%03o", (unsigned char)*c);
        }
    }
    printf("\"\n");
    return 0;
}
