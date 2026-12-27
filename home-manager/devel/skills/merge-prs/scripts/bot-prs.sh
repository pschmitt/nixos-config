#!/usr/bin/env bash
# List open bot PRs (Renovate, Dependabot, pschmitt-bot, pschmitt-ci, github-actions) in an owner's
# repositories, skipping archived repositories, as OWNER/REPO#N lines with
# author and title. Archived repositories go to stderr as one summary line.
# Usage: bot-prs.sh [OWNER]   (default: pschmitt)
set -euo pipefail

owner=${1:-pschmitt}
# Renovate and Dependabot are GitHub Apps; pschmitt-bot opens the nix-update
# PRs ("chore: update <pkg> from X to Y") in nixos-config; github-actions opens
# the "flake: update inputs" PRs (and non-dependency ones, e.g. fork syncs).
authors=(app/renovate app/dependabot pschmitt-bot app/pschmitt-ci app/github-actions)

prs=$(for a in "${authors[@]}"; do
  gh search prs --owner "$owner" --state open --author "$a" --limit 1000 \
    --json repository,number,title,author
done | jq -s 'add // []')

mapfile -t repos < <(jq -r '.[].repository.nameWithOwner' <<<"$prs" | sort -u)
archived=()
for r in "${repos[@]}"; do
  [[ $(gh api "repos/$r" -q .archived) == true ]] && archived+=("$r")
done

jq -r --argjson skip "$(printf '%s\n' "${archived[@]}" | jq -R . | jq -s 'map(select(length > 0))')" '
  .[] | select(.repository.nameWithOwner as $r | $skip | index($r) | not)
  | "\(.repository.nameWithOwner)#\(.number)\t\(.author.login)\t\(.title)"' <<<"$prs" | sort -V

if ((${#archived[@]})); then
  echo "skipped ${#archived[@]} archived repositories: ${archived[*]}" >&2
fi
