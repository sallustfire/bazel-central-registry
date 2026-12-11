#!/bin/bash
# notice.sh TITLE MESSAGE...: writes one GitHub Actions annotation at the level "notice".
#
# A job's log needs a sign-in to read, but its annotations don't: GitHub's API serves them for a
# public repository to anyone. So a row's facts (which commits it read, a build's first error, the
# script tests' result) are written here as well as to the log and the step summary.
#
# The message becomes one line: CRs are dropped, and %, CR and LF are escaped as the workflow
# command format asks, in the title too, with : and , as well. It is cut at 900 characters.
set -u
title="$1"; shift
msg="$*"
esc() {
    local s="$1"
    s="${s//'%'/%25}"; s="${s//$'\r'/}"; s="${s//$'\n'/%0A}"
    printf '%s' "$s"
}
t="$(esc "$title")"; t="${t//:/%3A}"; t="${t//,/%2C}"
msg="${msg//$'\r'/}"
printf '::notice title=%s::%s\n' "$t" "$(esc "${msg:0:900}")"
