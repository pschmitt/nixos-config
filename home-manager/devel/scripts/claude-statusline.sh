#!/usr/bin/env bash
set -euo pipefail

branch=""
default_branch=""
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git branch --show-current 2>/dev/null || true)
  default_ref=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [[ "$default_ref" == */* ]]; then
    default_branch="${default_ref#*/}"
  fi
fi

config_dir="${CLAUDE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/claude}"
account=$(jq -r '.oauthAccount.emailAddress // empty' "$config_dir/.claude.json" 2>/dev/null || true)

if [[ "${CLAUDE_STATUSLINE_CLIPROXY:-}" == "1" ]]; then
  account_label="CPX"
elif [[ -n "$account" && "$account" == "${CLAUDE_STATUSLINE_WORK_EMAIL:-}" ]]; then
  account_label="WRK"
elif [[ -n "$account" && "$account" == "${CLAUDE_STATUSLINE_PERSONAL_EMAIL:-}" ]]; then
  account_label="PRS"
elif [[ -n "${CLAUDE_STATUSLINE_ACCOUNT:-}" ]]; then
  # Set by the claude wrappers: a setup-token login has no oauthAccount.
  account_label="$CLAUDE_STATUSLINE_ACCOUNT"
else
  account_label="${account:-email unavailable}"
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
filter_path="${CLAUDE_STATUSLINE_JQ:-$script_dir/claude-statusline.jq}"

exec jq -r \
  --arg branch "$branch" \
  --arg default_branch "$default_branch" \
  --arg account "$account_label" \
  -f "$filter_path"
