#!/usr/bin/env bash
# Start new interactive Claude Code sessions with an explicit --session-id,
# so the session ID shows up in the process command line. tmux-agents falls
# back to it when Claude's own per-process session file is missing.
# Expects CLAUDE_BIN (set by the Nix wrapper). CLAUDE_NO_SESSION_ID=1 disables.
#
# MCP servers can be trimmed per session, to save context (every server's
# tool list costs tokens on every turn):
#   --light            only the servers in CLAUDE_MCP_LIGHT_SERVERS, and no
#                      claude.ai connectors
#   --mcp-only LIST    only these Home Manager servers (comma-separated)
#   --mcp-drop LIST    all Home Manager servers except these
# CLAUDE_MCP_ONLY / CLAUDE_MCP_DROP do the same from the environment. The
# kept servers are passed with --strict-mcp-config, so their tools are named
# mcp__<server>__* instead of mcp__plugin_hm_<server>__*.

# Subcommands of `claude --help`: they take no session
SUBCOMMANDS_RE='^(agents|attach|auth|auto-mode|doctor|gateway|import|install|logs|mcp|plugin|purge|respawn|rm|setup-token|stop|ultrareview|update)$'

wants_session_id() {
  local arg

  if [[ -n "${CLAUDE_NO_SESSION_ID:-}" ]]
  then
    return 1
  fi

  for arg in "$@"
  do
    case "$arg" in
      -h|--help|-v|--version|-p|--print|-r|--resume|--resume=*|-c|--continue|--session-id|--session-id=*|--from-pr|--from-pr=*|--fork-session)
        return 1
        ;;
    esac
    if [[ "$arg" =~ $SUBCOMMANDS_RE ]]
    then
      return 1
    fi
  done
  return 0
}

# Tags the tmux pane with the Claude variant (claude, claude-work,
# claude-auto: the config dir name), for the colored window icon. The pane
# runs `claude` for all of them, so tmux cannot tell them apart otherwise.
tag_tmux_pane() {
  local arg agent

  if [[ -z "${TMUX_PANE:-}" ]] || ! command -v tmux >/dev/null 2>&1
  then
    return 0
  fi
  for arg in "$@"
  do
    case "$arg" in
      -h|--help|-v|--version|-p|--print)
        return 0
        ;;
    esac
    if [[ "$arg" =~ $SUBCOMMANDS_RE ]]
    then
      return 0
    fi
  done

  agent="${CLAUDE_CONFIG_DIR:-claude}"
  agent="${agent%/}"
  agent="${agent##*/}"
  agent="${agent#.}"
  tmux set-option -p -t "$TMUX_PANE" @agent "$agent" 2>/dev/null || true
}

# Writes the Home Manager MCP config, filtered by the only/drop lists, and
# prints its path.
filtered_mcp_config() {
  local only="$1" drop="$2" src dir out

  src="${CLAUDE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/claude}/skills/claude-code-home-manager/.mcp.json"
  if [[ ! -r "$src" ]]
  then
    echo "claude: no Home Manager MCP config at $src" >&2
    return 1
  fi
  dir="${XDG_RUNTIME_DIR:-/tmp}/claude-mcp"
  mkdir -p "$dir"
  chmod 700 "$dir"
  # Named by its inputs, so repeated launches reuse one file.
  out="$dir/$(printf '%s|%s|%s' "$(readlink -f "$src")" "$only" "$drop" | sha256sum | cut -c1-16).json"
  jq --arg only "$only" --arg drop "$drop" '
    def names($s): $s | gsub("[ ,]+"; " ") | ltrimstr(" ") | rtrimstr(" ") | split(" ");
    .mcpServers |= with_entries(
      select(
        ($only == "" or (.key | IN(names($only)[])))
        and ($drop == "" or (.key | IN(names($drop)[]) | not))
      )
    )
  ' "$src" > "$out.tmp"
  mv -f "$out.tmp" "$out"
  printf '%s\n' "$out"
}

main() {
  local sid only="${CLAUDE_MCP_ONLY:-}" drop="${CLAUDE_MCP_DROP:-}" mcp_config
  local -a args=()

  while (($# > 0))
  do
    case "$1" in
      --light)
        only="${CLAUDE_MCP_LIGHT_SERVERS:-concord}"
        export ENABLE_CLAUDEAI_MCP_SERVERS=false
        ;;
      --mcp-only|--mcp-drop)
        if (($# < 2))
        then
          echo "claude: $1 needs a list of servers" >&2
          return 2
        fi
        if [[ "$1" == --mcp-only ]]; then only="$2"; else drop="$2"; fi
        shift
        ;;
      --mcp-only=*)
        only="${1#*=}"
        ;;
      --mcp-drop=*)
        drop="${1#*=}"
        ;;
      *)
        args+=("$1")
        ;;
    esac
    shift
  done
  set -- "${args[@]}"

  if [[ -n "$only" || -n "$drop" ]]
  then
    mcp_config="$(filtered_mcp_config "$only" "$drop")" || return 1
    set -- --strict-mcp-config "--mcp-config=$mcp_config" "$@"
  fi

  tag_tmux_pane "$@"

  if wants_session_id "$@" && sid="$(cat /proc/sys/kernel/random/uuid 2>/dev/null)" && [[ -n "$sid" ]]
  then
    exec "$CLAUDE_BIN" --session-id "$sid" "$@"
  fi
  exec "$CLAUDE_BIN" "$@"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
