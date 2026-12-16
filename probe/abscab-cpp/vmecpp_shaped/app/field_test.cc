#include "app/field.h"

#include "abscab/abscab.hh"
#include "gtest/gtest.h"

namespace {

const double kPi = 3.14159265358979323846;

TEST(Field, LongWire) {
  const absl::StatusOr<double> b = WireField(123.0, 0.132);
  ASSERT_TRUE(b.ok());
  const double expected = abscab::MU_0 * 123.0 / (2.0 * kPi * 0.132);
  EXPECT_NEAR(*b, expected, 1e-12 * expected);
}

TEST(Field, LoopCentre) {
  // mu_0 I / (2 R); 4000 straight segments differ from the circle by far less than 1e-6.
  const double expected = abscab::MU_0 * 10.0 / (2.0 * 0.5);
  EXPECT_NEAR(LoopCentreField(10.0, 0.5), expected, 1e-6 * expected);
}

TEST(Field, RefusesZeroDistance) { EXPECT_FALSE(WireField(1.0, 0.0).ok()); }

}  // namespace
