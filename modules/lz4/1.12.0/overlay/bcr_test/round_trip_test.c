#define LZ4F_STATIC_LINKING_ONLY
#include <lz4.h>
#include <lz4hc.h>
#include <lz4frame.h>
#include <lz4file.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FAIL(...) do { fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); return 1; } while (0)

/* 9 MB of words picked at random from a short list: compressible, with matches across the
   512 KB job boundaries, so linked blocks use the previous job's 64 KB as their dictionary. */
static char* make_input(size_t n) {
    static const char* const words[] = {"lz4 ", "frame ", "block ", "worker ", "thread ", "linked ",
                                        "independent ", "checksum "};
    char* p = malloc(n);
    unsigned x = 12345;
    size_t i = 0, k;
    while (i < n) {
        const char* w;
        x = x * 1103515245u + 12345u;
        w = words[(x >> 16) & 7];
        for (k = 0; w[k] && i < n; k++) p[i++] = w[k];
    }
    return p;
}

static size_t frame(const char* src, size_t n, char** out, unsigned workers, LZ4F_blockMode_t mode, int level) {
    LZ4F_preferences_t p;
    size_t cap, r;
    memset(&p, 0, sizeof(p));
    p.frameInfo.blockMode = mode;
    p.frameInfo.contentChecksumFlag = LZ4F_contentChecksumEnabled;
    p.frameInfo.blockChecksumFlag = LZ4F_blockChecksumEnabled;
    p.compressionLevel = level;
    p.nbWorkers = workers;
    cap = LZ4F_compressFrameBound(n, &p);
    *out = malloc(cap);
    r = LZ4F_compressFrame(*out, cap, src, n, &p);
    return LZ4F_isError(r) ? 0 : r;
}

static int unframe(const char* src, size_t n, const char* want, size_t wn) {
    LZ4F_dctx* d;
    char* out = malloc(wn + 1);
    size_t sn = n, dn = wn + 1, r;
    int bad;
    if (LZ4F_isError(LZ4F_createDecompressionContext(&d, LZ4F_VERSION))) return 1;
    r = LZ4F_decompress(d, out, &dn, src, &sn, NULL);
    bad = LZ4F_isError(r) || r != 0 || dn != wn || memcmp(out, want, wn) != 0;
    LZ4F_freeDecompressionContext(d);
    free(out);
    return bad;
}

int main(int argc, char** argv) {
    const size_t n = 9u << 20;
    char* in = make_input(n);
    char *c, *d, *serial, *threaded;
    int cn, dn, mode, level;
    unsigned max = LZ4F_getMaxNbWorkers();

    if ((EXPECT_WORKERS && max == 0) || (!EXPECT_WORKERS && max != 0))
        FAIL("LZ4F_getMaxNbWorkers() = %u, expected %s", max, EXPECT_WORKERS ? "> 0" : "0");

    /* Block API, fast and HC. */
    c = malloc(LZ4_compressBound((int)n));
    d = malloc(n);
    cn = LZ4_compress_default(in, c, (int)n, LZ4_compressBound((int)n));
    if (cn <= 0) FAIL("LZ4_compress_default");
    dn = LZ4_decompress_safe(c, d, cn, (int)n);
    if (dn != (int)n || memcmp(in, d, n)) FAIL("LZ4 block round trip");
    cn = LZ4_compress_HC(in, c, (int)n, LZ4_compressBound((int)n), LZ4HC_CLEVEL_DEFAULT);
    if (cn <= 0) FAIL("LZ4_compress_HC");
    dn = LZ4_decompress_safe(c, d, cn, (int)n);
    if (dn != (int)n || memcmp(in, d, n)) FAIL("LZ4 HC round trip");

    /* Frames: four workers must write what one worker writes, in both block modes and at a fast and
       an HC level, and decompress back. (With linked blocks, any nbWorkers above 0 cuts the frame
       into 512 KB jobs, with or without threads, so 0 workers writes another, equally valid frame.) */
    for (mode = 0; mode < 2; mode++) {
        for (level = 0; level <= 9; level += 9) {
            size_t sn = frame(in, n, &serial, 1, mode ? LZ4F_blockIndependent : LZ4F_blockLinked, level);
            size_t tn = frame(in, n, &threaded, 4, mode ? LZ4F_blockIndependent : LZ4F_blockLinked, level);
            if (!sn || !tn) FAIL("frame compress, mode %d level %d", mode, level);
            if (sn != tn || memcmp(serial, threaded, sn)) FAIL("4 workers differ from 1, mode %d level %d", mode, level);
            if (unframe(threaded, tn, in, n)) FAIL("frame round trip, mode %d level %d", mode, level);
            free(serial);
            free(threaded);
        }
    }

    /* An empty input: a frame with no blocks, by one worker and by four. */
    {
        unsigned w;
        for (w = 1; w <= 4; w += 3) {
            size_t en = frame(in, 0, &c, w, LZ4F_blockLinked, 0);
            if (!en || unframe(c, en, in, 0)) FAIL("empty frame, %u workers", w);
            free(c);
        }
        c = malloc(LZ4_compressBound((int)n));
    }

    /* lz4file.h, through a file in the test's temporary directory (Windows' tmpfile() writes to the
       drive's root, which a test may not). */
    {
        char path[4096];
        const char* t = getenv("TEST_TMPDIR");
        FILE* f;
        LZ4_writeFile_t* w;
        LZ4_readFile_t* r;
        char* back = malloc(n);
        size_t got = 0, k;
        snprintf(path, sizeof(path), "%s/lz4file_test.lz4", t ? t : ".");
        f = fopen(path, "w+b");
        if (!f) FAIL("fopen %s", path);
        if (LZ4F_isError(LZ4F_writeOpen(&w, f, NULL))) FAIL("LZ4F_writeOpen");
        if (LZ4F_isError(LZ4F_write(w, in, n))) FAIL("LZ4F_write");
        if (LZ4F_isError(LZ4F_writeClose(w))) FAIL("LZ4F_writeClose");
        rewind(f);
        if (LZ4F_isError(LZ4F_readOpen(&r, f))) FAIL("LZ4F_readOpen");
        while (got < n) {
            k = LZ4F_read(r, back + got, n - got);
            if (LZ4F_isError(k) || k == 0) break;
            got += k;
        }
        LZ4F_readClose(r);
        fclose(f);
        if (got != n || memcmp(in, back, n)) FAIL("lz4file round trip");
        free(back);
    }

    if (argc > 1) {  /* Write one threaded frame for an outside decoder. */
        FILE* o = fopen(argv[1], "wb");
        size_t tn = frame(in, n, &threaded, 4, LZ4F_blockLinked, 0);
        if (!o || fwrite(threaded, 1, tn, o) != tn) FAIL("write %s", argv[1]);
        fclose(o);
        o = fopen(argv[2], "wb");
        fwrite(in, 1, n, o);
        fclose(o);
    }
    printf("ok: LZ4F_getMaxNbWorkers() = %u\n", max);
    return 0;
}
