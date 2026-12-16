#include <cmath>
#include <vector>

#include "abscab/abscab.hh"

// A straight wire 2000 km long, seen 0.132 m from its middle, has the field of an infinite one,
// B = mu_0 I / (2 pi r), in the azimuthal direction (here y).
int main() {
  const double pi = 3.14159265358979323846;
  const double current = 123.0;
  const double r = 0.132;
  const std::vector<double> vx = {0.0, 0.0}, vy = {0.0, 0.0}, vz = {-1.0e6, 1.0e6};
  const std::vector<double> ex = {r}, ey = {0.0}, ez = {0.0};
  // The routine adds into its targets.
  std::vector<double> bx(1, 0.0), by(1, 0.0), bz(1, 0.0);
  abscab::magneticFieldPolygonFilament(2, vx.data(), vy.data(), vz.data(), current, 1, ex.data(),
                                       ey.data(), ez.data(), bx.data(), by.data(), bz.data());
  const double expected = abscab::MU_0 * current / (2.0 * pi * r);
  const double tolerance = 1.0e-12 * expected;
  return std::fabs(by[0] - expected) <= tolerance && std::fabs(bx[0]) <= tolerance &&
                 std::fabs(bz[0]) <= tolerance
             ? 0
             : 1;
}
