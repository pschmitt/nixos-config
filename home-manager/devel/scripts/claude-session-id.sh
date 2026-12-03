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

main() {
  local sid

  if wants_session_id "$@" && sid="$(cat /proc/sys/kernel/random/uuid 2>/dev/null)" && [[ -n "$sid" ]]
  then
    exec "$CLAUDE_BIN" --session-id "$sid" "$@"
  fi
  exec "$CLAUDE_BIN" "$@"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
