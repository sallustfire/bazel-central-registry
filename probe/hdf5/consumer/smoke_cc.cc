// The HDF5 probe's C++ consumer: HDF5's C headers compile as C++ and the library links into a C++
// program. It creates and closes an HDF5 file at argv[1]. Exit 0 only if all holds.
#include <cstdio>

#include "hdf5.h"

int main(int argc, char** argv) {
  if (argc != 2) {
    std::fprintf(stderr, "usage: smoke_cc FILE\n");
    return 2;
  }
  unsigned maj = 0, min = 0, rel = 0;
  if (H5get_libversion(&maj, &min, &rel) < 0 || maj != 2 || min != 3 || rel != 0) return 1;
  hid_t file = H5Fcreate(argv[1], H5F_ACC_TRUNC, H5P_DEFAULT, H5P_DEFAULT);
  if (file < 0 || H5Fclose(file) < 0) return 1;
  std::printf("HDF5 %u.%u.%u from C++: created %s\n", maj, min, rel, argv[1]);
  return 0;
}
