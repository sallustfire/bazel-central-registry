#!/bin/bash
# tools.sh REGISTRY_TREE [--cmake]: the probe's own Python tools, in a virtual environment at
# W/venv, its Scripts or bin folder put first on PATH for later steps (GITHUB_PATH), and PROBE_PY
# set to its Python (GITHUB_ENV):
# - PyYAML, for presubmit.py, at the version and with the hashes in the registry's own
#   tools/requirements_lock.txt (REGISTRY_TREE is this run's checkout).
# - With --cmake: CMake CMAKE_VERSION and Ninja NINJA_VERSION from PyPI's wheels, pinned by version
#   and by every wheel's SHA-256 in requirements_tools.txt beside this script, for libzip_checks.sh.
# The Python is the one the workflow's setup-python step installed.
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: tools.sh REGISTRY_TREE [--cmake]"; exit 2; }
LOCK="$1/tools/requirements_lock.txt"
[ -f "$LOCK" ] || { echo "::error::no $LOCK"; exit 1; }
python -m venv "$W/venv"
if [ -d "$W/venv/Scripts" ]; then B="$W/venv/Scripts"; else B="$W/venv/bin"; fi
PY="$B/python"
awk 'tolower($0) ~ /^pyyaml==/ {on=1} on {print; if ($0 !~ /\\[ \t]*$/) exit}' "$LOCK" > "$W/requirements-yaml.txt"
grep -qiE '^pyyaml==[0-9.]+' "$W/requirements-yaml.txt" || { echo "::error::no pyyaml pin in $LOCK"; exit 1; }
grep -q -- '--hash=sha256:' "$W/requirements-yaml.txt" || { echo "::error::the lock's pyyaml pin has no hashes"; exit 1; }
"$PY" -m pip install --disable-pip-version-check -q --only-binary=:all: --no-deps --require-hashes \
  -r "$W/requirements-yaml.txt"
T="PyYAML $("$PY" -c 'import yaml; print(yaml.__version__)' | tr -d '\r')"
if [ "${2:-}" = --cmake ]; then
  REQ="$(dirname "$0")/requirements_tools.txt"
  grep -qx "cmake==${CMAKE_VERSION:?} \\\\" "$REQ" && grep -qx "ninja==${NINJA_VERSION:?} \\\\" "$REQ" \
    || { echo "::error::$REQ does not pin cmake $CMAKE_VERSION and ninja $NINJA_VERSION"; exit 1; }
  "$PY" -m pip install --disable-pip-version-check -q --only-binary=:all: --no-deps --require-hashes -r "$REQ"
  T="$T, $("$B/cmake" --version | sed -n 1p | tr -d '\r'), ninja $("$B/ninja" --version | tr -d '\r')"
fi
echo "$T"
echo "$B" >> "${GITHUB_PATH:-/dev/null}"
echo "PROBE_PY=$PY" >> "${GITHUB_ENV:-/dev/null}"
echo "- Tools: $T" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
