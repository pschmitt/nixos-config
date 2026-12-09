#!/usr/bin/env bash
# Ask Renovate to rebase PRs by ticking the rebase checkbox in the PR body.
# Usage: renovate-rebase.sh OWNER/REPO#N...
set -euo pipefail

# gh pr view prints a multi-line "gh event listen" hint on stderr; drop it, keep real errors.
pr_view() {
  gh pr view "$@" 2> >(sed '/^hint: /,/^  - Event subscriptions/d' >&2)
}

for pr in "$@"; do
  repo=${pr%#*}
  num=${pr#*#}
  body=$(pr_view "$num" -R "$repo" --json body -q .body)
  new=${body/'- [ ] <!-- rebase-check -->'/'- [x] <!-- rebase-check -->'}
  if [[ "$new" == "$body" ]]; then
    echo "$pr: no unticked rebase checkbox"
    continue
  fi
  gh api -X PATCH "repos/$repo/pulls/$num" -f body="$new" >/dev/null
  echo "$pr: rebase requested"
done
