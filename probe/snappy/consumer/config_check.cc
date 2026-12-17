// The CI probe's check of snappy 1.3.1's generated headers (not part of the module). Each #error
// names the value that differs from what the module's selects promise for this platform and
// compiler; the program prints the values it saw.
#include <cstddef>
#include <cstdio>

#include "config.h"
#include "snappy-stubs-public.h"

#if defined(_WIN32)
#if !defined(HAVE_WINDOWS_H) || HAVE_WINDOWS_H != 1
#error "config: HAVE_WINDOWS_H must be 1 on Windows"
#endif
#if defined(HAVE_FUNC_MMAP) || defined(HAVE_FUNC_SYSCONF)
#error "config: HAVE_FUNC_MMAP and HAVE_FUNC_SYSCONF must be unset on Windows"
#endif
// The iovec switch: Windows gets snappy's own iovec.
static_assert(sizeof(snappy::iovec) == sizeof(void*) + sizeof(size_t),
              "config: snappy::iovec missing on Windows");
#else
#if defined(HAVE_WINDOWS_H)
#error "config: HAVE_WINDOWS_H must be unset off Windows"
#endif
#if !defined(HAVE_FUNC_MMAP) || HAVE_FUNC_MMAP != 1 || !defined(HAVE_FUNC_SYSCONF) || \
    HAVE_FUNC_SYSCONF != 1
#error "config: HAVE_FUNC_MMAP and HAVE_FUNC_SYSCONF must be 1 off Windows"
#endif
// The iovec switch: elsewhere snappy-stubs-public.h includes <sys/uio.h>.
static_assert(sizeof(::iovec) == sizeof(void*) + sizeof(size_t),
              "config: <sys/uio.h> iovec missing");
#endif

// Keyed on the compiler, not on Windows: only cl.exe lacks the attribute; clang-cl and MinGW keep it.
#if defined(_MSC_VER) && !defined(__clang__)
#if defined(HAVE_ATTRIBUTE_ALWAYS_INLINE)
#error "config: HAVE_ATTRIBUTE_ALWAYS_INLINE must be unset for cl.exe"
#endif
#define PROBE_ALWAYS_INLINE 0
#else
#if !defined(HAVE_ATTRIBUTE_ALWAYS_INLINE) || HAVE_ATTRIBUTE_ALWAYS_INLINE != 1
#error "config: HAVE_ATTRIBUTE_ALWAYS_INLINE must be 1 for this compiler"
#endif
#define PROBE_ALWAYS_INLINE 1
#endif

#if defined(__aarch64__) || defined(_M_ARM64)
#if !defined(SNAPPY_HAVE_NEON) || SNAPPY_HAVE_NEON != 1
#error "config: SNAPPY_HAVE_NEON must be 1 on AArch64"
#endif
#define PROBE_NEON 1
#else
#if defined(SNAPPY_HAVE_NEON)
#error "config: SNAPPY_HAVE_NEON must be unset off AArch64"
#endif
#define PROBE_NEON 0
#endif

#if defined(SNAPPY_HAVE_SSSE3) || defined(SNAPPY_HAVE_BMI2) || defined(SNAPPY_HAVE_X86_CRC32) || \
    defined(SNAPPY_HAVE_NEON_CRC32) || defined(SNAPPY_RVV_1) || defined(SNAPPY_RVV_0_7)
#error "config: the CPU macros the module leaves unset are set"
#endif

#define PROBE_PREFETCH 0
#if defined(__has_builtin)
#if __has_builtin(__builtin_prefetch)
#if !defined(HAVE_BUILTIN_PREFETCH) || HAVE_BUILTIN_PREFETCH != 1
#error "config: HAVE_BUILTIN_PREFETCH must be 1 where __builtin_prefetch exists"
#endif
#undef PROBE_PREFETCH
#define PROBE_PREFETCH 1
#endif
#endif

int main() {
#if defined(_WIN32)
  const int windows_h = HAVE_WINDOWS_H, mmap_sysconf = 0, own_iovec = 1;
#else
  const int windows_h = 0, mmap_sysconf = HAVE_FUNC_MMAP && HAVE_FUNC_SYSCONF, own_iovec = 0;
#endif
  std::printf(
      "config: windows_h=%d mmap_sysconf=%d own_iovec=%d always_inline=%d neon=%d prefetch=%d "
      "snappy=%d.%d.%d\n",
      windows_h, mmap_sysconf, own_iovec, PROBE_ALWAYS_INLINE, PROBE_NEON, PROBE_PREFETCH,
      SNAPPY_MAJOR, SNAPPY_MINOR, SNAPPY_PATCHLEVEL);
  return 0;
}
