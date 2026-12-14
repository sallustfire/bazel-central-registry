/* The HDF5 probe's C consumer: writes ten integers to a new HDF5 file at argv[1], reads them back
 * and compares, and checks that the library reports version 2.3.0. Exit 0 only if all holds. */
#include <stdio.h>

#include "hdf5.h"

int main(int argc, char **argv) {
  unsigned maj = 0, min = 0, rel = 0;
  int out[10], in[10], i;
  hsize_t dims[1] = {10};
  hid_t file, space, set;
  if (argc != 2) {
    fprintf(stderr, "usage: smoke FILE\n");
    return 2;
  }
  if (H5get_libversion(&maj, &min, &rel) < 0) return 1;
  printf("HDF5 library %u.%u.%u, header %d.%d.%d\n", maj, min, rel, H5_VERS_MAJOR, H5_VERS_MINOR,
         H5_VERS_RELEASE);
  if (maj != 2 || min != 3 || rel != 0) return 1;
  for (i = 0; i < 10; i++) out[i] = i * i - 7;
  file = H5Fcreate(argv[1], H5F_ACC_TRUNC, H5P_DEFAULT, H5P_DEFAULT);
  if (file < 0) return 1;
  space = H5Screate_simple(1, dims, NULL);
  set = H5Dcreate2(file, "squares", H5T_NATIVE_INT, space, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT);
  if (space < 0 || set < 0) return 1;
  if (H5Dwrite(set, H5T_NATIVE_INT, H5S_ALL, H5S_ALL, H5P_DEFAULT, out) < 0) return 1;
  if (H5Dclose(set) < 0 || H5Sclose(space) < 0 || H5Fclose(file) < 0) return 1;
  file = H5Fopen(argv[1], H5F_ACC_RDONLY, H5P_DEFAULT);
  if (file < 0) return 1;
  set = H5Dopen2(file, "squares", H5P_DEFAULT);
  if (set < 0) return 1;
  if (H5Dread(set, H5T_NATIVE_INT, H5S_ALL, H5S_ALL, H5P_DEFAULT, in) < 0) return 1;
  if (H5Dclose(set) < 0 || H5Fclose(file) < 0) return 1;
  for (i = 0; i < 10; i++) {
    if (in[i] != out[i]) {
      fprintf(stderr, "element %d: read %d, wrote %d\n", i, in[i], out[i]);
      return 1;
    }
  }
  printf("wrote and read back 10 integers in %s\n", argv[1]);
  return 0;
}
