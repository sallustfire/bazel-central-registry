#!/bin/bash
# guard.sh: run from the root of this run's checkout, after the workflow's first step has fetched
# this branch to refs/probe/this and each module branch to refs/probe/<module>. Fails unless:
# - this branch's head is the commit the run was started for (GITHUB_SHA);
# - each module branch's head is the commit the workflow pins for it, and that commit and the base
#   commit (BASE_COMMIT, the registry's main the three branches were cut from) are ancestors of
#   this branch's head;
# - since the base, this branch changes only the three modules' folders and the probe's own files
#   (probe/windows-dep-fixes/ and its workflow);
# - each module's folder here is byte for byte its branch head's, so a row tests exactly the
#   commit that a registry pull request from that branch would carry.
set -euo pipefail
THIS="$(git rev-parse refs/probe/this)"
echo "$GITHUB_REF: $THIS (this run: $GITHUB_SHA)"
[ "$THIS" = "$GITHUB_SHA" ] || { echo "::error::$GITHUB_REF moved since this run started: $THIS"; exit 1; }
git merge-base --is-ancestor "$BASE_COMMIT" "$THIS" || { echo "::error::this branch does not sit on the base $BASE_COMMIT"; exit 1; }
ALLOWED='^(probe/windows-dep-fixes/|\.github/workflows/windows-dep-fixes-probe\.yml$'
for m in libzip libxml2 boringssl; do
  up="$(echo "$m" | tr 'a-z' 'A-Z')"
  b="$(printenv "${up}_BRANCH")"; c="$(printenv "${up}_COMMIT")"
  got="$(git rev-parse "refs/probe/$m")"
  echo "$b: $got (pinned: $c)"
  [ "$got" = "$c" ] || { echo "::error::$b is at $got, not the pinned $c"; exit 1; }
  git merge-base --is-ancestor "$c" "$THIS" || { echo "::error::this branch does not hold $b's head $c"; exit 1; }
  git merge-base --is-ancestor "$BASE_COMMIT" "$c" || { echo "::error::$b's head does not sit on the base $BASE_COMMIT"; exit 1; }
  git diff --quiet "$c" "$THIS" -- "modules/$m" || { echo "::error::modules/$m differs from $b's head: $(git diff --name-only "$c" "$THIS" -- "modules/$m" | tr '\n' ' ')"; exit 1; }
  ALLOWED="$ALLOWED|modules/$m/"
done
ALLOWED="$ALLOWED)"
MORE="$(git diff --no-renames --name-only "$BASE_COMMIT" "$THIS" | grep -vE "$ALLOWED" || true)"
[ -z "$MORE" ] || { echo "::error::this branch changes more than the three modules and the probe since the base: $(echo "$MORE" | tr '\n' ' ')"; exit 1; }
echo "guard.sh: the three module folders are their branch heads', on the base $BASE_COMMIT; nothing else changed but the probe"
