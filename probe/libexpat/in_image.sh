#!/usr/bin/env bash
# in_image.sh: run users.sh for one row inside a container of IMAGE, the image of the platform that
# the user's own presubmit runs on, in place of the runner itself.
#
# The registry's presubmit runs each Linux task in a Docker image that bazelci.py names by digest
# (gcr.io/bazel-public/ubuntu2204@sha256:... for its "ubuntu2204"). A GitHub runner is not that
# machine: ubuntu-24.04's image carries Apache, and git's test suite starts Apache for its HTTP
# tests when it finds one, where those tests then fail (with any libexpat), while the presubmit's
# image has no Apache and skips them. Inside IMAGE the row sees the presubmit's own system: its OS,
# compiler and linker, and its tools.
#
# The container gets W at the same path, and runs users.sh as a user with the runner's uid, so
# that the files it writes in W stay the runner's. Bazel is BAZELISK, a file in W that the job
# has fetched and checked. The row's settings pass through as they are; the step summary goes to a
# file in W, appended to the job's own afterwards. Before users.sh, the container must report
# IMAGE_OS (from /etc/os-release, e.g. "ubuntu 22.04"), or the row is a probe fault.
#
# Needs IMAGE, IMAGE_OS, BAZELISK and the users.sh settings. Exit: users.sh's own, or 2 when the
# container could not run it.
set -uo pipefail

: "${IMAGE:?}" "${IMAGE_OS:?}" "${BAZELISK:?}" "${W:?}"
[ -x "$BAZELISK" ] || { echo "::error::probe: $BAZELISK is not an executable file"; exit 2; }
case "$BAZELISK" in "$W"/*) ;; *) echo "::error::probe: $BAZELISK is not under $W"; exit 2 ;; esac
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
INNER_SUMMARY="$W/summary-image.md"
: > "$INNER_SUMMARY"

docker pull -q "$IMAGE" || { echo "::error::probe: docker pull $IMAGE failed"; exit 2; }

ENVS=()
for v in W PIN_REGISTRY EXTRA_REGISTRIES DEP DEP_VERSION DEP_LABEL USER_MODULE USER_VERSION USER_KIND \
         MODULE_PATH USER_TARGETS USER_TESTS USER_FLAGS USER_SHELL ROOT_PATCH EXPECT EXPECT_RE \
         CONTROL_DEP_VERSION USE_BAZEL_VERSION IMAGE_OS; do
  ENVS+=(-e "$v=${!v-}")
done

# The container's script: check the OS, say what it has, add the user, run users.sh as that user.
# shellcheck disable=SC2016 # expanded in the container
INNER='
set -uo pipefail
. /etc/os-release
echo "image OS: $PRETTY_NAME (${ID} ${VERSION_ID})"
[ "${ID} ${VERSION_ID}" = "$IMAGE_OS" ] || { echo "::error::probe: the image is ${ID} ${VERSION_ID}, not $IMAGE_OS"; exit 2; }
echo "compiler: $(cc --version | sed -n 1p)"; echo "linker: $(ld --version | sed -n 1p)"
for t in apache2 httpd lighttpd nginx; do command -v "$t" > /dev/null && echo "has $t: $(command -v "$t")"; done
echo "id before: $(id)"
useradd -m -d /probe-home -u "$HOST_UID" -s /bin/bash probe > /dev/null 2>&1 || { echo "::error::probe: could not add a user with uid $HOST_UID"; exit 2; }
exec su -s /bin/bash probe -c "cd \"\$W\" && env PATH=\"$PATH\" bash \"\$W/probe/users.sh\""
'
rc=0
docker run --rm -i -v "$W:$W" "${ENVS[@]}" \
  -e HOST_UID="$(id -u)" -e GITHUB_STEP_SUMMARY="$INNER_SUMMARY" \
  -e BZL="$BAZELISK --nosystem_rc --nohome_rc" \
  "$IMAGE" bash -c "$INNER" || rc=$?
{ echo "- in $IMAGE"; cat "$INNER_SUMMARY"; } >> "$SUMMARY"
case "$rc" in 0|1|2) exit "$rc" ;; *) echo "::error::probe: the container exited $rc"; exit 2 ;; esac
