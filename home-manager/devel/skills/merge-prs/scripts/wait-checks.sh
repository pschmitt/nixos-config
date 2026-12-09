#!/usr/bin/env bash
# Wait until no check on the given PR heads is pending (or the PR is closed).
# Usage: TIMEOUT=2400 wait-checks.sh OWNER/REPO#N...
# Run it in the background; exits 0 when settled, 124 on timeout.
set -euo pipefail

deadline=$(( $(date +%s) + ${TIMEOUT:-2400} ))
query='if .state != "OPEN" then "0" else
  ([.statusCheckRollup[]
    | select(((.conclusion // .state) // "") | test("^(|PENDING|QUEUED|IN_PROGRESS|EXPECTED)$"))]
   | length | tostring) end'

while :; do
  pending=()
  for pr in "$@"; do
    n=$(gh pr view "${pr#*#}" -R "${pr%#*}" --json state,statusCheckRollup -q "$query" 2>/dev/null || echo 1)
    [[ "$n" == 0 ]] || pending+=("$pr")
  done
  if (( ${#pending[@]} == 0 )); then
    echo "all settled"
    exit 0
  fi
  if (( $(date +%s) >= deadline )); then
    echo "timeout, still pending: ${pending[*]}"
    exit 124
  fi
  sleep 60
done
