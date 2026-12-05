#!/usr/bin/env bash
# Start new interactive Claude Code sessions with an explicit --session-id,
# so the session ID shows up in the process command line. tmux-agents falls
# back to it when Claude's own per-process session file is missing.
# Expects CLAUDE_BIN (set by the Nix wrapper). CLAUDE_NO_SESSION_ID=1 disables.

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

main() {
  local sid

  tag_tmux_pane "$@"

  if wants_session_id "$@" && sid="$(cat /proc/sys/kernel/random/uuid 2>/dev/null)" && [[ -n "$sid" ]]
  then
    exec "$CLAUDE_BIN" --session-id "$sid" "$@"
  fi
  exec "$CLAUDE_BIN" "$@"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
