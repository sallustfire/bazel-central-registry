// Prints whether the compiler contracted a*b+c into one fused multiply-add, in one expression and
// across two statements. With x = 1 + 2^-27, x*x = 1 + 2^-26 + 2^-54 exactly; rounded to double
// it is 1 + 2^-26. So x*x - (1 + 2^-26) is 2^-54 when fused and 0 when not. The inputs come from
// volatile objects, so nothing is folded at compile time.
#include <cmath>
#include <cstdio>

static volatile double input_x = 0.0;
static volatile double input_c = 0.0;

static double one_expression(double a, double b, double c) { return a * b + c; }

static double two_statements(double a, double b, double c) {
  const double t = a * b;
  return t + c;
}

int main() {
  input_x = 1.0 + std::ldexp(1.0, -27);
  input_c = -(1.0 + std::ldexp(1.0, -26));
  const double x = input_x, c = input_c;
  const double expr = one_expression(x, x, c);
  const double stmt = two_statements(x, x, c);
  std::printf("contract_report: one expression %s (%.17g); two statements %s (%.17g)\n",
              expr != 0.0 ? "FUSED" : "not fused", expr, stmt != 0.0 ? "FUSED" : "not fused", stmt);
  return 0;
}
