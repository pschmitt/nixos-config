#!/usr/bin/env bash
# Print the last lines before the first "##[error]" of every failed GitHub
# Actions job on a PR's head commit.
# Usage: failed-logs.sh OWNER/REPO N [LINES]
set -euo pipefail

# gh pr view prints a multi-line "gh event listen" hint on stderr; drop it, keep real errors.
pr_view() {
  gh pr view "$@" 2> >(sed '/^hint: /,/^  - Event subscriptions/d' >&2)
}

repo=$1
num=$2
lines=${3:-25}
sha=$(pr_view "$num" -R "$repo" --json headRefOid -q .headRefOid)
log=$(mktemp)
trap 'rm -f -- "$log"' EXIT

for id in $(gh run list -R "$repo" -c "$sha" -L 20 --json databaseId,conclusion \
  -q '.[] | select(.conclusion == "failure") | .databaseId'); do
  gh run view "$id" -R "$repo" --log-failed \
    | awk -F'\t' '{ sub(/^\xef\xbb\xbf/, "", $3); sub(/^[0-9TZ:.-]+ ?/, "", $3); print $1 "| " $3 }' \
    | sed -E 's/\x1b\[[0-9;]*m//g' > "$log"
  cut -d'|' -f1 "$log" | sort -u | while IFS= read -r job; do
    echo "### run $id :: $job"
    grep -F "$job| " "$log" \
      | grep -vE 'Post job|Cleaning up|Terminate orphan|##\[(end)?group\]' \
      | grep -B"$lines" -m1 -E '##\[error\]' \
      | grep -v '##\[error\]Process completed' || true
  done
done
