#!/bin/bash
# manifests.sh: read each program's manifest (resource 1) back with the Windows SDK's mt.exe and
# fail unless it sets the UTF-8 code page and holds trustInfo once (CVE-2024-47611).
# Reads PROGRAMS (cquery's paths, relative to the current directory) and W from the environment.
set -u
test -n "${PROGRAMS:-}" || { echo "::error::PROGRAMS is empty: no program to read"; exit 1; }
MT="$(ls "/c/Program Files (x86)/Windows Kits/10/bin/"*/x64/mt.exe 2>/dev/null | sort -V | tail -1 || true)"
test -n "$MT" || { echo "::error::no mt.exe in the Windows SDK"; exit 1; }
echo "mt.exe: $MT"
rc=0; n=0
for p in $PROGRAMS; do
  n=$((n + 1))
  rm -f "$W/m.xml"
  "$MT" -nologo "-inputresource:$(cygpath -w "$p");#1" "-out:$(cygpath -w "$W/m.xml")" || { echo "::error::$p: no manifest resource 1"; rc=1; continue; }
  if grep -q '<activeCodePage[^>]*>UTF-8</activeCodePage>' "$W/m.xml" && [ "$(grep -o '<trustInfo' "$W/m.xml" | wc -l | tr -d ' ')" = 1 ]; then
    echo "OK $p"
  else
    echo "::error::$p: the manifest lacks the UTF-8 code page, or has trustInfo twice"; cat "$W/m.xml"; rc=1
  fi
done
[ "$n" = 4 ] || { echo "::error::expected 4 programs, got $n"; rc=1; }
echo "- Manifests of $n programs: exit $rc" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit $rc
