#!/usr/bin/env bash
# Regenerates the golden files with the cmake on PATH: CMake 3.28.3 made the
# committed ones, on Linux x86_64 (the probes' results agree on every
# platform the module supports, threads.h on all but Windows).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
build="$(mktemp -d)"
trap 'rm -rf "${build}"' EXIT
cmake -S "${here}" -B "${build}" >"${build}.log" 2>&1 || { cat "${build}.log"; exit 1; }
rm -f "${build}.log"
for name in linked package package_quoted probes semantics semantics_at_only semantics_escape_quotes threads; do
    cp "${build}/${name}.h" "${here}/${name}.h"
done
cmake --version | head -n 1
