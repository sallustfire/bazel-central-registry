/* htslib consumer for consumer.sh (plan 1.6): in a fresh temporary directory it
 * writes and reads back a BGZF file, then one SAM record through a SAM file and
 * a BAM file, and prints hts_version() and hts_features(). Any mismatch exits
 * non-zero. Both include spellings of the public headers are used. It also prints
 * the hFILE schemes, all of them and libcurl's, and whether the libcurl plugin is
 * present (plan S4: the network contract). */
#include <htslib/hts.h>
#include <htslib/hfile.h>
#include "htslib/bgzf.h"
#include <htslib/sam.h>
#include "htslib/kstring.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _MSC_VER
/* MSVC's library has no <unistd.h>: unlink is in <io.h>, rmdir and mkdir in <direct.h>. Nor
 * ssize_t, which htslib's own header supplies there. */
#include <direct.h>
#include <htslib/hts_os.h>
#else
#include <unistd.h>
#endif

#ifdef _WIN32
/* MSVC's C library has no mkdtemp (plan S7); MinGW-w64 14's stdlib.h declares one. A helper with
 * a name of its own serves both. */
#include <io.h>
static char *make_temp_dir(char *template) {
    if (_mktemp(template) == NULL || mkdir(template) != 0) return NULL;
    return template;
}
#else
#define make_temp_dir mkdtemp
#endif

static int fail(const char *what);

static int cmp_str(const void *a, const void *b) {
    return strcmp(*(const char *const *)a, *(const char *const *)b);
}

static int print_schemes(const char *label, const char *plugin) {
    const char *list[256];
    int n = 256;
    if (hfile_list_schemes(plugin, list, &n) < 0) return fail("hfile_list_schemes");
    qsort(list, (size_t)n, sizeof list[0], cmp_str);
    printf("%s:", label);
    for (int i = 0; i < n; i++) printf(" %s", list[i]);
    printf("\n");
    return 0;
}

static int fail(const char *what) {
    fprintf(stderr, "consumer: %s failed\n", what);
    return 1;
}

static int bgzf_round_trip(const char *dir) {
    static const char text[] = "chr1\t100\t200\tconsumer\n";
    char path[4096], buf[256];
    snprintf(path, sizeof path, "%s/round_trip.gz", dir);
    BGZF *w = bgzf_open(path, "w");
    if (!w) return fail("bgzf_open(w)");
    if (bgzf_write(w, text, strlen(text)) != (ssize_t)strlen(text)) return fail("bgzf_write");
    if (bgzf_close(w) != 0) return fail("bgzf_close(w)");
    BGZF *r = bgzf_open(path, "r");
    if (!r) return fail("bgzf_open(r)");
    ssize_t n = bgzf_read(r, buf, sizeof buf);
    if (n != (ssize_t)strlen(text) || memcmp(buf, text, (size_t)n) != 0) return fail("bgzf round trip");
    if (bgzf_close(r) != 0) return fail("bgzf_close(r)");
    unlink(path);
    printf("bgzf: %zd bytes round trip\n", n);
    return 0;
}

static int sam_round_trip(const char *dir, const char *ext, const char *mode) {
    static const char header[] = "@HD\tVN:1.6\tSO:unsorted\n@SQ\tSN:chr1\tLN:1000\n";
    static const char record[] = "read1\t0\tchr1\t100\t60\t4M\t*\t0\t0\tACGT\tIIII";
    char path[4096];
    snprintf(path, sizeof path, "%s/round_trip.%s", dir, ext);

    sam_hdr_t *h = sam_hdr_init();
    if (!h || sam_hdr_add_lines(h, header, 0) != 0) return fail("sam_hdr_add_lines");
    bam1_t *b = bam_init1();
    kstring_t ks = {0, 0, NULL};
    kputs(record, &ks);
    if (sam_parse1(&ks, h, b) < 0) return fail("sam_parse1");
    samFile *out = sam_open(path, mode);
    if (!out) return fail("sam_open(w)");
    if (sam_hdr_write(out, h) != 0) return fail("sam_hdr_write");
    if (sam_write1(out, h, b) < 0) return fail("sam_write1");
    if (sam_close(out) != 0) return fail("sam_close(w)");

    samFile *in = sam_open(path, "r");
    if (!in) return fail("sam_open(r)");
    sam_hdr_t *h2 = sam_hdr_read(in);
    if (!h2) return fail("sam_hdr_read");
    bam1_t *b2 = bam_init1();
    if (sam_read1(in, h2, b2) < 0) return fail("sam_read1");
    kstring_t back = {0, 0, NULL};
    if (sam_format1(h2, b2, &back) < 0) return fail("sam_format1");
    if (strcmp(back.s, record) != 0) {
        fprintf(stderr, "consumer: %s record differs:\n  wrote %s\n  read  %s\n", ext, record, back.s);
        return 1;
    }
    if (b2->core.pos != 99 || strcmp(sam_hdr_tid2name(h2, b2->core.tid), "chr1") != 0)
        return fail("record position");
    if (sam_read1(in, h2, b2) != -1) return fail("end of file");
    char *desc = hts_format_description(hts_get_format(in)); /* malloc'd; the caller frees it */
    printf("%s: record round trip (%s)\n", ext, desc);
    free(desc);
    sam_close(in);
    unlink(path);
    free(ks.s);
    free(back.s);
    bam_destroy1(b);
    bam_destroy1(b2);
    sam_hdr_destroy(h);
    sam_hdr_destroy(h2);
    return 0;
}

int main(void) {
    const char *tmp = getenv("TEST_TMPDIR");
    if (!tmp || !*tmp) tmp = getenv("TMPDIR");
    if (!tmp || !*tmp) tmp = "/tmp";
    char dir[4096];
    snprintf(dir, sizeof dir, "%s/htslib-consumer.XXXXXX", tmp);
    if (!make_temp_dir(dir)) return fail("mkdtemp");

    int rc = bgzf_round_trip(dir) || sam_round_trip(dir, "sam", "w") || sam_round_trip(dir, "bam", "wb");
    rmdir(dir);
    if (rc) return 1;

    static const struct { unsigned bit; const char *name; } features[] = {
        {HTS_FEATURE_CONFIGURE, "CONFIGURE"}, {HTS_FEATURE_PLUGINS, "PLUGINS"},
        {HTS_FEATURE_LIBCURL, "LIBCURL"},     {HTS_FEATURE_S3, "S3"},
        {HTS_FEATURE_GCS, "GCS"},             {HTS_FEATURE_LIBDEFLATE, "LIBDEFLATE"},
        {HTS_FEATURE_LZMA, "LZMA"},           {HTS_FEATURE_BZIP2, "BZIP2"},
        {HTS_FEATURE_HTSCODECS, "HTSCODECS"}, {HTS_FEATURE_CC, "CC"},
        {HTS_FEATURE_CFLAGS, "CFLAGS"},       {HTS_FEATURE_CPPFLAGS, "CPPFLAGS"},
        {HTS_FEATURE_LDFLAGS, "LDFLAGS"},
    };
    unsigned f = hts_features(), known = 0;
    printf("hts_version: %s\n", hts_version());
    printf("sizeof(off_t): %u\n", (unsigned)sizeof(off_t));
    printf("hts_features: 0x%08x\n", f);
    printf("feature names:");
    for (size_t i = 0; i < sizeof features / sizeof features[0]; i++) {
        known |= features[i].bit;
        if (f & features[i].bit) printf(" %s", features[i].name);
    }
    if (f & ~known) printf(" UNKNOWN(0x%x)", f & ~known);
    printf("\nhts_feature_string: %s\n", hts_feature_string());
    if (print_schemes("schemes", NULL) || print_schemes("libcurl schemes", "libcurl")) return 1;
    printf("libcurl plugin: %d\n", hfile_has_plugin("libcurl"));
    printf("CONSUMER OK\n");
    return 0;
}
