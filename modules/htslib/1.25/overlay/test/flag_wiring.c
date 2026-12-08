/* Checks that the library this build linked is the arm its flags select: hts_features() and the
 * registered hFILE schemes against EXPECT_* defines. */
#include <stdio.h>
#include <string.h>

#include "htslib/hfile.h"
#include "htslib/hts.h"

static int failures = 0;

static void expect(const char *flag, int on, const char *what, int got) {
    if (got == on) return;
    fprintf(stderr, "flag_wiring: %s is %s, but %s is %s\n", flag, on ? "on" : "off", what,
            got ? "present" : "absent");
    failures++;
}

static int has_scheme(const char *scheme) {
    const char *list[64];
    int n = 64;
    if (hfile_list_schemes(NULL, list, &n) < 0) {
        fprintf(stderr, "flag_wiring: hfile_list_schemes failed\n");
        failures++;
        return 0;
    }
    for (int i = 0; i < n; i++)
        if (strcmp(list[i], scheme) == 0) return 1;
    return 0;
}

int main(void) {
    const unsigned f = hts_features();
    const int s3 = EXPECT_LIBCURL && (EXPECT_CURL_HMAC || EXPECT_COMMONCRYPTO);
    printf("flag_wiring: hts_features() = 0x%08x (%s)\n", f, hts_feature_string());

    expect("--@htslib//:bz2", EXPECT_BZIP2, "HTS_FEATURE_BZIP2", !!(f & HTS_FEATURE_BZIP2));
    expect("--@htslib//:lzma", EXPECT_LZMA, "HTS_FEATURE_LZMA", !!(f & HTS_FEATURE_LZMA));
    expect("--@htslib//:libdeflate", EXPECT_LIBDEFLATE, "HTS_FEATURE_LIBDEFLATE",
           !!(f & HTS_FEATURE_LIBDEFLATE));
    expect("--@htslib//:libcurl", EXPECT_LIBCURL, "HTS_FEATURE_LIBCURL", !!(f & HTS_FEATURE_LIBCURL));
    expect("--@htslib//:libcurl", EXPECT_LIBCURL, "HTS_FEATURE_GCS", !!(f & HTS_FEATURE_GCS));
    expect("--@htslib//:libcurl", EXPECT_LIBCURL, "the libcurl hFILE plugin",
           hfile_has_plugin("libcurl"));
    expect("--@htslib//:libcurl", EXPECT_LIBCURL, "the gs:// scheme", has_scheme("gs"));
    expect("S3 (--@htslib//:libcurl with an HMAC from --@curl//:ssl_lib or CommonCrypto)", s3,
           "HTS_FEATURE_S3", !!(f & HTS_FEATURE_S3));
    expect("S3 (--@htslib//:libcurl with an HMAC from --@curl//:ssl_lib or CommonCrypto)", s3,
           "the s3:// scheme", has_scheme("s3"));
    expect("configure's PACKAGE_URL", 1, "HTS_FEATURE_CONFIGURE", !!(f & HTS_FEATURE_CONFIGURE));
    expect("htscodecs", 1, "HTS_FEATURE_HTSCODECS", !!(f & HTS_FEATURE_HTSCODECS));
    expect("plugins", 0, "HTS_FEATURE_PLUGINS", !!(f & HTS_FEATURE_PLUGINS));

    if (failures) return 1;
    printf("flag_wiring: OK\n");
    return 0;
}
