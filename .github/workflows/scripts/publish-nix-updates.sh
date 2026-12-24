#!/usr/bin/env bash
# Open or update one pull request per package update in $UPDATES. The updates
# come from jobs that ran other people's code: check every field, and let
# publish-pr.sh check the patch.

set -euo pipefail

main() {
  local dir package old new auto_merge title labels failed=0
  for dir in "${UPDATES:?}"/*/
  do
    [[ -f "${dir}meta.json" ]] || continue
    package="$(jq -r .package "${dir}meta.json")"
    old="$(jq -r .old "${dir}meta.json")"
    new="$(jq -r .new "${dir}meta.json")"
    auto_merge="$(jq -r .auto_merge "${dir}meta.json")"
    if [[ ! "$package" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ||
      ! "$old$new" =~ ^[A-Za-z0-9._+~-]*$ ||
      "$(basename "$dir")" != "nix-update-${package}" ]]
    then
      echo "::error::Refusing the update in $(basename "$dir"): unexpected package or version"
      failed=1
      continue
    fi

    if [[ ! -s "${dir}change.patch" ]]
    then
      echo "${package}: nothing changed below pkgs/"
      continue
    fi

    title="chore: update ${package}"
    if [[ -n "$old" && -n "$new" && "$old" != "$new" ]]
    then
      title+=" from ${old} to ${new}"
    fi
    # Only an opt-in: merge-checked-updates.py checks the change itself.
    labels=""
    if [[ "$auto_merge" == true ]]
    then
      labels="nix-update-patch"
    fi

    echo "::group::${title}"
    if ! PATCH="${dir}change.patch" \
      BODY_FILE="${dir}body.md" \
      ALLOWED_PATHS="pkgs/" \
      BRANCH="chore/nix-update/${package}" \
      TITLE="$title" \
      LABELS="$labels" \
      GIT_NAME="gh-brkn-lol" \
      GIT_EMAIL="github@brkn.lol" \
      .ci-workflows/.github/actions/publish-pr/publish-pr.sh
    then
      failed=1
    fi
    echo "::endgroup::"
  done
  return "$failed"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
