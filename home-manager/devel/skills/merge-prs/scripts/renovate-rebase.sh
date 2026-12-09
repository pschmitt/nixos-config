#!/usr/bin/env bash
# Ask Renovate to rebase PRs by ticking the rebase checkbox in the PR body.
# Usage: renovate-rebase.sh OWNER/REPO#N...
set -euo pipefail

for pr in "$@"; do
  repo=${pr%#*}
  num=${pr#*#}
  body=$(gh pr view "$num" -R "$repo" --json body -q .body)
  new=${body/'- [ ] <!-- rebase-check -->'/'- [x] <!-- rebase-check -->'}
  if [[ "$new" == "$body" ]]; then
    echo "$pr: no unticked rebase checkbox"
    continue
  fi
  gh api -X PATCH "repos/$repo/pulls/$num" -f body="$new" >/dev/null
  echo "$pr: rebase requested"
done
