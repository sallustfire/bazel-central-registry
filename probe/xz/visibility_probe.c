/* The test program of gnulib's gl_VISIBILITY, which upstream's configure compiles with
   -fvisibility=hidden -Werror to set HAVE_VISIBILITY (the overlay's xz_cv_cc_visibility check has
   the same lines). MinGW-w64 GCC rejects the attribute there, so config.h.mingw-x86_64-stock
   says 0; clang for x86_64-w64-windows-gnu accepts it, so configure run with clang says 1. The
   MinGW job compiles this with the hermetic clang to learn which value configure would write; the
   "mingw_gcc" job compiles it to an object with MSYS2's GCC, as configure does (GCC reports the
   attribute only when it writes code, so -fsyntax-only would pass there). */
extern __attribute__((__visibility__("hidden"))) int hiddenvar;
extern __attribute__((__visibility__("default"))) int exportedvar;
extern __attribute__((__visibility__("hidden"))) int hiddenfunc (void);
extern __attribute__((__visibility__("default"))) int exportedfunc (void);
void dummyfunc (void);
int hiddenvar;
int exportedvar;
int hiddenfunc (void) { return 51; }
int exportedfunc (void) { return 1225736919; }
void dummyfunc (void) {}
int main (void) { return 0; }
