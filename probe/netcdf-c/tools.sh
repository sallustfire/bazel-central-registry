#!/bin/bash
# tools.sh REGISTRY_TREE: the HDF5 probe's (ci-probe/hdf5-2.3.0-r9), unchanged but for this line;
# PyYAML is unused here. The probe's own tools, in a virtual environment at W/venv, put first on
# PATH for later steps (GITHUB_PATH):
# - CMake CMAKE_VERSION and Ninja NINJA_VERSION from PyPI's wheels, for upstream's own configure
#   (cmake_ref.sh). The same CMake on every row, and the one the module's reference header came from
#   (3.28.3), so that a header difference is the module's, not a CMake release's. Pinned by version
#   and by every wheel's SHA-256, in requirements_tools.txt beside this script.
# - PyYAML, for presubmit.py, at the version and with the hashes in the registry's own
#   tools/requirements_lock.txt at the pinned commit (REGISTRY_TREE is a checkout of it).
# The Python is the one the workflow's setup-python step installed.
set -euo pipefail
[ $# = 1 ] || { echo "usage: tools.sh REGISTRY_TREE"; exit 2; }
LOCK="$1/tools/requirements_lock.txt"
[ -f "$LOCK" ] || { echo "::error::no $LOCK"; exit 1; }
python -m venv "$W/venv"
if [ -d "$W/venv/Scripts" ]; then B="$W/venv/Scripts"; else B="$W/venv/bin"; fi
PY="$B/python"
REQ="$(dirname "$0")/requirements_tools.txt"
grep -qx "cmake==${CMAKE_VERSION:?} \\\\" "$REQ" && grep -qx "ninja==${NINJA_VERSION:?} \\\\" "$REQ" \
  || { echo "::error::$REQ does not pin cmake $CMAKE_VERSION and ninja $NINJA_VERSION"; exit 1; }
"$PY" -m pip install --disable-pip-version-check -q --only-binary=:all: --no-deps --require-hashes \
  -r "$REQ"
# The pyyaml block of the lock: its pin line and the hash lines that continue it.
awk 'tolower($0) ~ /^pyyaml==/ {on=1} on {print; if ($0 !~ /\\[ \t]*$/) exit}' "$LOCK" > "$W/requirements-yaml.txt"
grep -qiE '^pyyaml==[0-9.]+' "$W/requirements-yaml.txt" || { echo "::error::no pyyaml pin in $LOCK"; exit 1; }
grep -q -- '--hash=sha256:' "$W/requirements-yaml.txt" || { echo "::error::the lock's pyyaml pin has no hashes"; exit 1; }
"$PY" -m pip install --disable-pip-version-check -q --only-binary=:all: --no-deps --require-hashes \
  -r "$W/requirements-yaml.txt"
"$PY" -c 'import yaml; print("PyYAML", yaml.__version__)'
"$B/cmake" --version | sed -n 1p
echo "ninja $("$B/ninja" --version)"
echo "$B" >> "${GITHUB_PATH:-/dev/null}"
echo "PROBE_PY=$PY" >> "${GITHUB_ENV:-/dev/null}"
echo "- Tools: $("$B/cmake" --version | sed -n 1p | tr -d '\r'), ninja $("$B/ninja" --version | tr -d '\r'), PyYAML $(sed -n 1p "$W/requirements-yaml.txt" | cut -d= -f3 | tr -d ' \\')" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
