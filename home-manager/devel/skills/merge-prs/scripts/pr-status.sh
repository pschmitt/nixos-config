#!/usr/bin/env bash
# One line per open PR: head, mergeable, merge state, check counts, failing checks.
# Usage: pr-status.sh OWNER/REPO#N...
set -euo pipefail

for pr in "$@"; do
  gh pr view "${pr#*#}" -R "${pr%#*}" \
    --json state,mergeable,mergeStateStatus,statusCheckRollup,headRefOid \
    | jq -r --arg pr "$pr" 'select(.state == "OPEN") | [
        $pr, .headRefOid[0:7], .mergeable, .mergeStateStatus,
        ([.statusCheckRollup[] | (.conclusion // .status // .state)]
          | group_by(.) | map("\(.[0])=\(length)") | join(",")),
        ([.statusCheckRollup[] | select((.conclusion // .state) == "FAILURE")
          | (.name // .context)] | join(";"))[0:90]
      ] | @tsv'
done | column -t -s $'\t'
