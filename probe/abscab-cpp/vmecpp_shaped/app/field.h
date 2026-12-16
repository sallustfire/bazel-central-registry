#ifndef APP_FIELD_H_
#define APP_FIELD_H_

#include "absl/status/statusor.h"

// The field of a long straight wire at distance r, through the interleaved polygon routine with
// one thread, as vmecpp's free-boundary code calls it.
absl::StatusOr<double> WireField(double current, double r);

// The axial field at the centre of a circular loop made of many straight segments, through the
// struct-of-arrays polygon routine with its default arguments, as vmecpp's field provider calls it.
double LoopCentreField(double current, double radius);

#endif  // APP_FIELD_H_
