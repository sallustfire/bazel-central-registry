#include "app/field.h"

#include <cmath>
#include <vector>

#include "abscab/abscab.hh"

absl::StatusOr<double> WireField(double current, double r) {
  if (!(r > 0.0)) return absl::InvalidArgumentError("r must be positive");
  double vertices[6] = {0.0, 0.0, -1.0e6, 0.0, 0.0, 1.0e6};
  double eval_pos[3] = {r, 0.0, 0.0};
  double field[3] = {0.0, 0.0, 0.0};  // the routine adds into its target
  abscab::magneticFieldPolygonFilament(2, vertices, current, 1, eval_pos, field, 1);
  return field[1];
}

double LoopCentreField(double current, double radius) {
  const double pi = 3.14159265358979323846;
  const int n = 4001;
  std::vector<double> x(n), y(n), z(n, 0.0);
  for (int i = 0; i < n; ++i) {
    const double phi = 2.0 * pi * i / (n - 1);
    x[i] = radius * std::cos(phi);
    y[i] = radius * std::sin(phi);
  }
  double ex = 0.0, ey = 0.0, ez = 0.0, bx = 0.0, by = 0.0, bz = 0.0;
  abscab::magneticFieldPolygonFilament(n, x.data(), y.data(), z.data(), current, 1, &ex, &ey, &ez,
                                       &bx, &by, &bz);
  return bz;
}
