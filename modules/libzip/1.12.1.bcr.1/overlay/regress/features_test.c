/* Checks that libzip registers the compression and encryption methods that
   its build flags enable, and none that they leave out. The expected values
   come from the flags, through EXPECT_* definitions. */

#include <stdio.h>

#include "zip.h"

static int check(const char *what, int got, int want) {
    if (got != want) {
        fprintf(stderr, "%s: supported is %d, expected %d\n", what, got, want);
        return 1;
    }
    printf("%s: %s\n", what, got ? "supported" : "not supported");
    return 0;
}

static int check_compression(const char *what, zip_int32_t method, int want) {
    return check(what, zip_compression_method_supported(method, 1), want) + check(what, zip_compression_method_supported(method, 0), want);
}

int main(void) {
    int failed = 0;

    failed += check_compression("deflate", ZIP_CM_DEFLATE, 1);
    failed += check_compression("bzip2", ZIP_CM_BZIP2, EXPECT_BZIP2);
    failed += check_compression("lzma", ZIP_CM_LZMA, EXPECT_LZMA);
    failed += check_compression("xz", ZIP_CM_XZ, EXPECT_LZMA);
    failed += check_compression("zstd", ZIP_CM_ZSTD, EXPECT_ZSTD);
    failed += check("traditional PKWARE encryption", zip_encryption_method_supported(ZIP_EM_TRAD_PKWARE, 1), 1);
    failed += check("AES-128 encryption", zip_encryption_method_supported(ZIP_EM_AES_128, 1), EXPECT_CRYPTO);
    failed += check("AES-256 encryption", zip_encryption_method_supported(ZIP_EM_AES_256, 1), EXPECT_CRYPTO);

    return failed ? 1 : 0;
}
