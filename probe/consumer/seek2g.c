/* The 2 GB check: reads 5 bytes at offset 3,000,000,000 of a sparse file through hopen, hseek,
 * hread and htell, as a consumer of the module would. Writes the file itself when given -w.
 *   seek2g [-w] FILE   prints "sizeof(off_t)=N hseek=N htell=N read=STR" and exits 0 on HELLO. */
#include <htslib/hfile.h>
#include <htslib/hts_os.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    const char *path = argv[argc - 1];
    char buf[6] = {0};
    if (argc == 3 && strcmp(argv[1], "-w") == 0) {
        hFILE *w = hopen(path, "w");
        if (w == NULL || hseek(w, 3000000000LL, SEEK_SET) < 0 || hwrite(w, "HELLO", 5) != 5 || hclose(w) != 0) {
            printf("write failed\n");
            return 2;
        }
    }
    hFILE *f = hopen(path, "r");
    if (f == NULL) {
        printf("hopen failed\n");
        return 2;
    }
    off_t at = hseek(f, 3000000000LL, SEEK_SET);
    ssize_t n = hread(f, buf, 5);
    off_t tell = htell(f);
    if (hclose(f) != 0) printf("hclose failed\n");
    printf("sizeof(off_t)=%d hseek=%lld htell=%lld read=%s (%d bytes)\n", (int)sizeof(off_t), (long long)at,
           (long long)tell, buf, (int)n);
    return at == 3000000000LL && n == 5 && strcmp(buf, "HELLO") == 0 ? 0 : 1;
}
