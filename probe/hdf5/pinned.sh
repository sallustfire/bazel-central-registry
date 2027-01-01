#!/bin/bash
# pinned.sh [--is-head]: every job's first check, run in a checkout of this branch's head. The registry
# tree under test is HDF5_REGISTRY_COMMIT (hdf5-probe-rows.yml, the only place that names it), and this
# fails unless:
# - this branch is that commit and one more on it, which changes only the probe's own files;
# - with --is-head (the source job, which every row waits for), that commit is the head of a branch of
#   this repository named hdf5-HDF5_VERSION or hdf5-HDF5_VERSION-..., so that what is tested is a draft
#   as it stands there. The rows don't ask again: the branch may move while they wait for a machine;
# - its parent holds no modules/hdf5, so that the whole module is in that one commit.
# Then it makes the job's work folder W (a path Windows programs read too), with this folder at
# W/probe and the registry entry at W/entry, and writes W, PIN_REGISTRY (the registry as the pinned
# commit has it) and HDF5_BASE_COMMIT (the pinned commit's parent) to GITHUB_ENV.
set -euo pipefail
PIN="${HDF5_REGISTRY_COMMIT:?}"; V="${HDF5_VERSION:?}"
fail() { echo "::error::$1"; exit 1; }
THIS="$(git rev-parse HEAD)"
ON="$(git rev-parse "$THIS^")"
[ "$ON" = "$PIN" ] || fail "this branch sits on $ON, not on the pinned $PIN"
MORE="$(git diff --no-renames --name-only "$PIN" "$THIS" | grep -vE '^(probe/hdf5/|\.github/workflows/hdf5-probe(-macos|-rows)?\.yml$)' || true)"
[ -z "$MORE" ] || fail "this branch changes more than the probe since the pin: $(echo "$MORE" | tr '\n' ' ')"
AT=
if [ "${1:-}" = --is-head ]; then
  HEADS="$(git ls-remote "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" "refs/heads/hdf5-$V" "refs/heads/hdf5-$V-*")"
  AT="$(echo "$HEADS" | tr -d '\r' | sed -n "s/^$PIN[[:space:]]*refs\/heads\///p" | tr '\n' ' ')"
  [ -n "$AT" ] || { echo "$HEADS"; fail "no hdf5-$V branch of $GITHUB_REPOSITORY is at the pinned $PIN"; }
fi
BASE="$(git rev-parse "$PIN^")"
[ -z "$(git ls-tree "$BASE" modules/hdf5)" ] || fail "the pinned commit's parent $BASE already has modules/hdf5"
echo "this run: $THIS; under test: $PIN${AT:+, the head of $AT}, on $BASE"
W="$RUNNER_TEMP/w"
[ "$RUNNER_OS" != Windows ] || W="$(cygpath -m "$RUNNER_TEMP")/w"
mkdir -p "$W"
cp -r probe/hdf5 "$W/probe"
cp -r "modules/hdf5/$V" "$W/entry"
{
  echo "W=$W"
  echo "PIN_REGISTRY=https://raw.githubusercontent.com/$GITHUB_REPOSITORY/$PIN"
  echo "HDF5_BASE_COMMIT=$BASE"
} >> "$GITHUB_ENV"
find "$W/entry" -type f | sort
