#!/usr/bin/env bash
# One line per open PR: head, mergeable, merge state, check counts, failing checks.
# Usage: pr-status.sh OWNER/REPO#N...
set -euo pipefail

# gh pr view prints a multi-line "gh event listen" hint on stderr; drop it, keep real errors.
pr_view() {
  gh pr view "$@" 2> >(sed '/^hint: /,/^  - Event subscriptions/d' >&2)
}

for pr in "$@"; do
  pr_view "${pr#*#}" -R "${pr%#*}" \
    --json state,mergeable,mergeStateStatus,statusCheckRollup,headRefOid \
    | jq -r --arg pr "$pr" 'select(.state == "OPEN") | [
        $pr, .headRefOid[0:7], .mergeable, .mergeStateStatus,
        ([.statusCheckRollup[] | (.conclusion // .status // .state)]
          | group_by(.) | map("\(.[0])=\(length)") | join(",")),
        ([.statusCheckRollup[] | select((.conclusion // .state) == "FAILURE")
          | (.name // .context)] | join(";"))[0:90]
      ] | @tsv'
done | column -t -s $'\t'
