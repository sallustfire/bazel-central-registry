/* Compresses a buffer with the multithreaded encoder into several blocks and decompresses it with
 * the multithreaded decoder, four threads each. */
#include <lzma.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int code(lzma_stream *strm, const uint8_t *in, size_t in_size, uint8_t *out,
                size_t out_size, size_t *written) {
    strm->next_in = in;
    strm->avail_in = in_size;
    strm->next_out = out;
    strm->avail_out = out_size;
    lzma_ret ret;
    do {
        ret = lzma_code(strm, LZMA_FINISH);
    } while (ret == LZMA_OK && strm->avail_out > 0);
    *written = out_size - strm->avail_out;
    lzma_end(strm);
    if (ret != LZMA_STREAM_END) {
        fprintf(stderr, "lzma_code: %d\n", (int)ret);
        return 1;
    }
    return 0;
}

int main(void) {
    size_t in_size = 4 * 1024 * 1024;
    uint8_t *in = malloc(in_size);
    uint8_t *compressed = malloc(in_size + 64 * 1024);
    uint8_t *out = malloc(in_size);
    if (in == NULL || compressed == NULL || out == NULL) return 1;
    uint32_t state = 1;
    for (size_t i = 0; i < in_size; ++i) {
        state = state * 1103515245u + 12345u;
        in[i] = (uint8_t)("abcdefgh"[(state >> 16) & 7]);
    }

    lzma_mt mt = {
        .threads = 4,
        .block_size = 256 * 1024,
        .preset = 1,
        .check = LZMA_CHECK_CRC32,
    };
    lzma_stream encoder = LZMA_STREAM_INIT;
    lzma_ret ret = lzma_stream_encoder_mt(&encoder, &mt);
    if (ret != LZMA_OK) {
        fprintf(stderr, "lzma_stream_encoder_mt: %d\n", (int)ret);
        return 1;
    }
    size_t compressed_size;
    if (code(&encoder, in, in_size, compressed, in_size + 64 * 1024, &compressed_size)) return 1;

    lzma_mt decoder_mt = {
        .threads = 4,
        .memlimit_threading = UINT64_MAX,
        .memlimit_stop = UINT64_MAX,
    };
    lzma_stream decoder = LZMA_STREAM_INIT;
    ret = lzma_stream_decoder_mt(&decoder, &decoder_mt);
    if (ret != LZMA_OK) {
        fprintf(stderr, "lzma_stream_decoder_mt: %d\n", (int)ret);
        return 1;
    }
    size_t out_size;
    if (code(&decoder, compressed, compressed_size, out, in_size, &out_size)) return 1;
    if (out_size != in_size || memcmp(in, out, in_size) != 0) {
        fprintf(stderr, "decoded data differs from the input\n");
        return 1;
    }
    return 0;
}
