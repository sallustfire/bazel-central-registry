// Prints whether this build has OpenMP on, and runs the library's struct-of-arrays polygon routine
// with three threads requested, which takes its parallel path when the library has OpenMP too.
#include <cstdio>
#include <vector>

#include "abscab/abscab.hh"

#ifdef _OPENMP
#include <omp.h>
#endif

int main() {
#ifdef _OPENMP
  std::printf("openmp_report: _OPENMP=%d, omp_get_max_threads()=%d\n", static_cast<int>(_OPENMP),
              omp_get_max_threads());
#else
  std::printf("openmp_report: _OPENMP is not defined\n");
#endif
  const std::vector<double> vx = {0.0, 0.0}, vy = {0.0, 0.0}, vz = {-1.0e6, 1.0e6};
  const std::vector<double> ex = {0.1, 0.2, 0.3, 0.4}, ey(4, 0.0), ez(4, 0.0);
  std::vector<double> bx(4, 0.0), by(4, 0.0), bz(4, 0.0);
  abscab::magneticFieldPolygonFilament(2, vx.data(), vy.data(), vz.data(), 1.0, 4, ex.data(),
                                       ey.data(), ez.data(), bx.data(), by.data(), bz.data(), 3);
  std::printf("openmp_report: B_y at 0.1 m from a long wire carrying 1 A: %.6e T\n", by[0]);
  return by[0] > 0.0 ? 0 : 1;
}
