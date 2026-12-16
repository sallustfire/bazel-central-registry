#!/usr/bin/env bash
# pin.sh: run from the root of a checkout of this probe branch, after the workflow's first step
# fetched this branch (refs/probe/this, the run's own commit) and the module branch
# (refs/probe/module, the pinned registry commit) and checked both heads. Checks that this branch
# sits on the pin and changes nothing but the probe's own files, then lays out the work folder:
# $W/probe (this folder) and $W/entry (the module's registry entry at the pin). Writes W and
# PIN_REGISTRY to $GITHUB_ENV.
set -euo pipefail
THIS="$(git rev-parse refs/probe/this)"
PIN="$ABSCAB_REGISTRY_COMMIT"
git merge-base --is-ancestor "$PIN" "$THIS" || { echo "::error::this branch does not sit on the pinned $PIN"; exit 1; }
git merge-base --is-ancestor "$ABSCAB_BASE_COMMIT" "$PIN" || { echo "::error::the pin does not sit on the base $ABSCAB_BASE_COMMIT"; exit 1; }
# --no-renames lists a rename by both paths, so a module file moved into the probe still counts.
CHANGED="$(git diff --no-renames --name-only "$PIN" "$THIS")" || { echo "::error::git diff failed"; exit 1; }
MORE="$(printf '%s\n' "$CHANGED" | grep -vE '^(probe/abscab-cpp/|\.github/workflows/abscab-cpp-probe\.yml$)' || true)"
[ -z "$MORE" ] || { echo "::error::this branch changes more than the probe since the pin: $(echo "$MORE" | tr '\n' ' ')"; exit 1; }
echo "probe commits on the pin: $(git rev-list --count "$PIN..$THIS")"
W="$RUNNER_TEMP/w"
[ "${RUNNER_OS:-}" != Windows ] || W="$(cygpath -m "$RUNNER_TEMP")/w"
mkdir -p "$W/entry"
cp -r probe/abscab-cpp "$W/probe"
# The entry as the pin has it, read from git, so the working tree can't stand in for it.
git -c core.autocrlf=false archive "$PIN" "modules/abscab-cpp/$ABSCAB_VERSION" | tar -x -f - -C "$W/entry" --strip-components=3
find "$W/entry" -type f | sort
echo "W=$W" >> "$GITHUB_ENV"
echo "PIN_REGISTRY=https://raw.githubusercontent.com/$GITHUB_REPOSITORY/$PIN" >> "$GITHUB_ENV"
