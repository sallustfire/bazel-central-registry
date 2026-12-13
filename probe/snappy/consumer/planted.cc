#include "snappy.h"
int main() { return snappy::MaxCompressedLength(1) > 0 ? 0 : 1; }
