#!/usr/bin/env bash
# Save the tmux layout (sessions, windows, panes, working directories) with
# the Claude Code and Codex sessions running in it, and restore it after a
# reboot: each agent pane resumes its own conversation by session ID.
# Other foreground commands are typed back into their pane without Enter.

usage() {
  cat <<EOF
Usage: $(basename "$0") ACTION [OPTIONS]

Actions:
  save [--quiet]       Snapshot the running tmux server (skipped when unchanged)
  restore [SNAPSHOT]   Recreate sessions from a snapshot. Default: the newest
                       snapshot taken before the current boot, else the newest.
                       Windows already there are skipped, so rerunning is safe;
                       inside tmux it switches to the restored session
  autorestore          Restore the last pre-boot snapshot once per boot (run by
                       the tmux config when the server starts)
  show [SNAPSHOT]      Print what a snapshot would restore
  list                 List snapshots

Options:
  -n, --dry-run        restore: print the tmux commands instead of running them
  -h, --help           Show this help

Snapshots live in \${XDG_STATE_HOME:-~/.local/state}/tmux-agents.
EOF
}

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-agents"
KEEP=50
SHELLS_RE='^-?(zsh|bash|sh|fish|dash)$'

# Descendants of a PID, breadth first
descendants() {
  local queue=("$1")
  local pid child
  while [[ ${#queue[@]} -gt 0 ]]
  do
    pid="${queue[0]}"
    queue=("${queue[@]:1}")
    while read -r child
    do
      [[ -z "$child" ]] && continue
      printf '%s\n' "$child"
      queue+=("$child")
    done < <(pgrep -P "$pid" 2>/dev/null)
  done
}

proc_env() {
  local pid="$1"
  local var="$2"
  tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | sed -n "s/^${var}=//p" | head -n 1
}

proc_args() {
  local pid="$1"
  local -n _args="$2"
  mapfile -d '' -t _args <"/proc/$pid/cmdline" 2>/dev/null
}

quote_cmd() {
  local out=""
  local arg
  for arg in "$@"
  do
    out+="${out:+ }$(printf '%q' "$arg")"
  done
  printf '%s' "$out"
}

# Prints a JSON agent object for a Claude Code process, or nothing
claude_agent() {
  local pid="$1"
  local cfg sid launcher arg prev=""
  local -a args keep=()

  cfg="$(proc_env "$pid" CLAUDE_CONFIG_DIR)"
  cfg="${cfg:-$HOME/.claude}"
  # Claude's per-process session file is authoritative (it follows /clear);
  # the --session-id/--resume argument is the fallback. The claude wrapper
  # passes --session-id to every new interactive session.
  sid="$(jq -r '.sessionId // empty' "$cfg/sessions/$pid.json" 2>/dev/null)"

  proc_args "$pid" args
  for arg in "${args[@]:1}"
  do
    case "$arg" in
      --resume=*|--session-id=*)
        sid="${sid:-${arg#*=}}"
        ;;
    esac
    case "$prev" in
      --resume|-r|--session-id)
        # A bare -r/--resume opens the picker: the next word is no ID
        if [[ "$arg" != -* ]]
        then
          sid="${sid:-$arg}"
        fi
        ;;
      --model|--permission-mode)
        keep+=("$prev" "$arg")
        ;;
    esac
    prev="$arg"
  done

  if [[ -z "$sid" ]]
  then
    printf 'warning: no session ID for claude PID %s\n' "$pid" >&2
    return 1
  fi

  # A wrapper named after the config dir (claude-work for ~/.config/claude-work)
  # sets that dir plus its own settings; fall back to plain claude.
  launcher="$(basename "$cfg")"
  launcher="${launcher#.}"
  if command -v "$launcher" >/dev/null 2>&1
  then
    launcher="$(quote_cmd "$launcher")"
  else
    launcher="CLAUDE_CONFIG_DIR=$(printf '%q' "$cfg") claude"
  fi

  jq -cn --arg id "$sid" --arg cfg "$cfg" \
    --arg cmd "$launcher $(quote_cmd "${keep[@]}" --resume "$sid")" \
    '{kind: "claude", id: $id, config_dir: $cfg, resume: $cmd}'
}

# Prints a JSON agent object for a Codex process, or nothing
codex_agent() {
  local pid="$1"
  local rollout sid home prefix="" arg prev=""
  local -a args keep=()

  rollout="$(find "/proc/$pid/fd" -maxdepth 1 -lname '*/rollout-*.jsonl' -printf '%l\n' 2>/dev/null | head -n 1)"
  sid="$(grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' <<<"${rollout##*/}" | tail -n 1)"
  if [[ -z "$sid" ]]
  then
    return 1
  fi

  proc_args "$pid" args
  for arg in "${args[@]:1}"
  do
    case "$prev" in
      -m|--model|-c|--config|-s|--sandbox|-a|--ask-for-approval|-p|--profile)
        keep+=("$prev" "$arg")
        prev=""
        continue
        ;;
    esac
    case "$arg" in
      --dangerously-*|--search|--full-auto|--yolo)
        keep+=("$arg")
        ;;
    esac
    prev="$arg"
  done

  home="$(proc_env "$pid" CODEX_HOME)"
  if [[ -n "$home" && "$home" != "${CODEX_HOME:-$HOME/.codex}" ]]
  then
    prefix="CODEX_HOME=$(printf '%q' "$home") "
  fi

  jq -cn --arg id "$sid" --arg rollout "$rollout" \
    --arg cmd "${prefix}codex resume $(quote_cmd "${keep[@]}" "$sid")" \
    '{kind: "codex", id: $id, rollout: $rollout, resume: $cmd}'
}

# Prints the agent JSON for the first agent below a pane's shell
pane_agent() {
  local pane_pid="$1"
  local pid comm
  while read -r pid
  do
    comm="$(cat "/proc/$pid/comm" 2>/dev/null)"
    case "$comm" in
      claude|.claude-wrapped)
        claude_agent "$pid" && return 0
        ;;
      codex|.codex-wrapped)
        codex_agent "$pid" && return 0
        ;;
    esac
  done < <(printf '%s\n' "$pane_pid" && descendants "$pane_pid")
  return 1
}

# The foreground command of a non-agent pane, quoted for retyping
pane_command() {
  local pane_pid="$1"
  local current="$2"
  local child
  local -a args

  if [[ "$current" =~ $SHELLS_RE ]]
  then
    return 0
  fi
  child="$(pgrep -oP "$pane_pid" 2>/dev/null || true)"
  [[ -z "$child" ]] && return 0
  proc_args "$child" args
  [[ ${#args[@]} -eq 0 ]] && return 0
  quote_cmd "${args[@]}"
}

snapshot_json() {
  local fmt sep=$'\x1f'
  local session widx wname wlayout wactive pidx pactive cwd ppid cur agent cmd
  fmt="#{session_name}${sep}#{window_index}${sep}#{window_name}${sep}#{window_layout}${sep}#{window_active}${sep}#{pane_index}${sep}#{pane_active}${sep}#{pane_current_path}${sep}#{pane_pid}${sep}#{pane_current_command}"

  # tmux-agentbar sidebars come back by themselves (its window hooks)
  tmux list-panes -a -f '#{!=:#{@agb_sidebar},1}' -F "$fmt" | while IFS="$sep" read -r session widx wname wlayout wactive pidx pactive cwd ppid cur
  do
    agent="$(pane_agent "$ppid" || true)"
    cmd=""
    if [[ -z "$agent" ]]
    then
      cmd="$(pane_command "$ppid" "$cur")"
    fi
    jq -cn \
      --arg session "$session" --argjson window "$widx" --arg name "$wname" \
      --arg layout "$wlayout" --argjson wactive "$wactive" \
      --argjson pane "$pidx" --argjson pactive "$pactive" --arg cwd "$cwd" \
      --argjson agent "${agent:-null}" --arg cmd "$cmd" \
      '{session: $session, window: $window, name: $name, layout: $layout,
        window_active: ($wactive == 1), pane: $pane, pane_active: ($pactive == 1),
        cwd: $cwd, agent: $agent, command: (if $cmd == "" then null else $cmd end)}'
  done | jq -s --arg host "$(uname -n)" --arg at "$(date -Iseconds)" \
    '{host: $host, saved_at: $at, panes: .}'
}

do_save() {
  local quiet="$1"
  local json latest file

  if ! tmux list-sessions >/dev/null 2>&1
  then
    # A server that was killed on purpose must not come back after the next
    # reboot: record an empty layout. Not while shutting down, though: the
    # server dies then too, and the last real snapshot is what we want.
    latest="$STATE_DIR/latest.json"
    if [[ -e "$latest" ]] && jq -e '.panes | length > 0' "$latest" >/dev/null 2>&1 &&
      [[ "$(systemctl is-system-running 2>/dev/null)" != stopping ]]
    then
      file="$STATE_DIR/$(date +%Y%m%dT%H%M%S).json"
      jq -n --arg host "$(uname -n)" --arg at "$(date -Iseconds)" \
        '{host: $host, saved_at: $at, panes: []}' >"$file" || return 1
      ln -sfn "$(basename "$file")" "$latest"
      [[ -z "$quiet" ]] && printf 'No tmux server running, recorded an empty layout\n' >&2
      return 0
    fi
    [[ -z "$quiet" ]] && printf 'No tmux server running, nothing saved\n' >&2
    return 0
  fi

  mkdir -p "$STATE_DIR" || return 1
  json="$(snapshot_json)" || return 1

  latest="$STATE_DIR/latest.json"
  if [[ -e "$latest" ]] && cmp -s <(jq -S 'del(.saved_at)' <<<"$json") <(jq -S 'del(.saved_at)' "$latest")
  then
    [[ -z "$quiet" ]] && printf 'Unchanged since %s\n' "$(readlink -f "$latest")"
    return 0
  fi

  file="$STATE_DIR/$(date +%Y%m%dT%H%M%S).json"
  printf '%s\n' "$json" >"$file" || return 1
  ln -sfn "$(basename "$file")" "$latest"

  # Prune old snapshots
  find "$STATE_DIR" -maxdepth 1 -name '2*.json' -printf '%f\n' | sort -r | tail -n +"$((KEEP + 1))" |
    while read -r old
    do
      rm -f "$STATE_DIR/$old"
    done

  if [[ -z "$quiet" ]]
  then
    printf 'Saved %s\n' "$file"
    do_show "$file"
  fi
}

# Newest snapshot older than this boot (an auto-save after boot would
# otherwise shadow the one we want), else the newest one unless PRE_BOOT_ONLY
default_snapshot() {
  local pre_boot_only="${1:-}"
  local boot f
  boot="$(awk '/^btime/ {print $2}' /proc/stat)"
  while read -r f
  do
    if [[ "$(stat -c %Y "$f")" -lt "$boot" ]]
    then
      printf '%s\n' "$f"
      return 0
    fi
  done < <(find "$STATE_DIR" -maxdepth 1 -name '2*.json' 2>/dev/null | sort -r)
  if [[ -z "$pre_boot_only" ]]
  then
    find "$STATE_DIR" -maxdepth 1 -name '2*.json' 2>/dev/null | sort -r | head -n 1
  fi
}

resolve_snapshot() {
  local snap="${1:-}"
  if [[ -z "$snap" ]]
  then
    snap="$(default_snapshot "${AUTO:-}")"
  elif [[ ! -e "$snap" && -e "$STATE_DIR/$snap" ]]
  then
    snap="$STATE_DIR/$snap"
  fi
  if [[ -z "$snap" || ! -r "$snap" ]]
  then
    printf 'No snapshot found in %s\n' "$STATE_DIR" >&2
    return 1
  fi
  printf '%s\n' "$snap"
}

do_show() {
  local snap
  snap="$(resolve_snapshot "${1:-}")" || return 1
  jq -r '"# \(.host), saved \(.saved_at)"' "$snap"
  jq -r '(.panes[] | "\(.session):\(.window).\(.pane)\t\(.name)\t\(.cwd)\t\(
      if .agent then .agent.resume elif .command then "(typed) " + .command else "" end)")' "$snap" |
    column -t -s $'\t'
}

do_list() {
  local f
  find "$STATE_DIR" -maxdepth 1 -name '2*.json' 2>/dev/null | sort -r | while read -r f
  do
    printf '%s  %s panes, %s agents\n' "$(basename "$f")" \
      "$(jq '.panes | length' "$f")" "$(jq '[.panes[] | select(.agent)] | length' "$f")"
  done
}

run_tmux() {
  if [[ -n "$DRY_RUN" ]]
  then
    printf 'tmux %s\n' "$(quote_cmd "$@")"
    return 0
  fi
  tmux "$@"
}

# Start an agent (with Enter) or type a plain command (without)
fill_pane() {
  local target="$1"
  local pane_json="$2"
  local resume cmd
  local id moved
  resume="$(jq -r '.agent.resume // empty' <<<"$pane_json")"
  cmd="$(jq -r '.command // empty' <<<"$pane_json")"
  id="$(jq -r '.agent.id // empty' <<<"$pane_json")"
  # agent-move leaves a marker when a session moved to another host: resuming
  # it here too would give two live copies of one conversation. Type the
  # resume command without Enter, behind a note, so it stays one keypress away.
  moved="$STATE_DIR/moved/$id"
  if [[ -n "$resume" && -n "$id" && -e "$moved" ]]
  then
    printf 'Not resuming %s: %s\n' "$id" "$(head -n1 "$moved")" >&2
    run_tmux send-keys -t "$target" -l "# moved: $(head -n1 "$moved"). To resume here anyway: $resume"
  elif [[ -n "$resume" ]]
  then
    run_tmux send-keys -t "$target" -l "$resume"
    run_tmux send-keys -t "$target" Enter
  elif [[ -n "$cmd" ]]
  then
    run_tmux send-keys -t "$target" -l "$cmd"
  fi
}

restore_window() {
  local session="$1"
  local panes="$2"
  local created_session="$3"
  local first name cwd layout ids target pane_id pane_json count

  first="$(jq -c '.[0]' <<<"$panes")"
  name="$(jq -r '.name' <<<"$first")"
  cwd="$(jq -r '.cwd' <<<"$first")"
  layout="$(jq -r '.layout' <<<"$first")"
  [[ -d "$cwd" ]] || cwd="$HOME"

  if [[ -n "$created_session" ]]
  then
    ids="$(run_tmux new-session -d -P -F '#{window_id} #{pane_id}' -s "$session" -n "$name" -c "$cwd")"
  else
    ids="$(run_tmux new-window -d -P -F '#{window_id} #{pane_id}' -t "$session:" -n "$name" -c "$cwd")"
  fi
  if [[ -n "$DRY_RUN" ]]
  then
    printf '%s\n' "$ids"
    ids="@$session:$name %new"
  fi
  read -r target pane_id <<<"$ids"

  fill_pane "$pane_id" "$first"
  count=1
  while read -r pane_json
  do
    cwd="$(jq -r '.cwd' <<<"$pane_json")"
    [[ -d "$cwd" ]] || cwd="$HOME"
    pane_id="$(run_tmux split-window -d -P -F '#{pane_id}' -t "$target" -c "$cwd")"
    [[ -n "$DRY_RUN" ]] && printf '%s\n' "$pane_id" && pane_id="%new"
    fill_pane "$pane_id" "$pane_json"
    count=$((count + 1))
  done < <(jq -c '.[1:][]' <<<"$panes")

  if [[ $count -gt 1 ]]
  then
    run_tmux select-layout -t "$target" "$layout" || true
  fi
  if jq -e 'any(.[]; .window_active)' <<<"$panes" >/dev/null
  then
    run_tmux select-window -t "$target"
  fi
}

# A session holding nothing but one window with an idle shell (as created by
# the tmux config at server start): its window ID, to drop after restoring
placeholder_window() {
  local session="$1"
  local -a panes
  mapfile -t panes < <(tmux list-panes -s -t "=$session" -F '#{window_id} #{pane_current_command}')
  if [[ ${#panes[@]} -eq 1 && "${panes[0]#* }" =~ $SHELLS_RE ]]
  then
    printf '%s\n' "${panes[0]%% *}"
  fi
}

# Why a window should not be appended to an existing session, if it shouldn't
skip_reason() {
  local win="$1"
  local existing="$2"
  local running="$3"
  local key

  # Agent windows: skip when their sessions already run somewhere in tmux.
  # Agents rename their windows, so names are no use here.
  if jq -e 'any(.[]; .agent)' <<<"$win" >/dev/null
  then
    if jq -e --arg running "$running" '($running | split("\n")) as $r | all(.[] | select(.agent); .agent.id as $id | $r | index($id))' <<<"$win" >/dev/null
    then
      printf 'agent already running'
    fi
    return 0
  fi

  # Other windows: running restore twice must not duplicate them
  key="$(jq -r '.[0] | "\(.name)\t\(.cwd)"' <<<"$win")"
  if grep -qxF -- "$key" <<<"$existing"
  then
    printf 'already there'
    return 0
  fi
  # A bare shell in $HOME carries nothing worth a window
  if jq -e --arg home "$HOME" 'all(.[]; .agent == null and .command == null and .cwd == $home)' <<<"$win" >/dev/null
  then
    printf 'idle shell in ~'
  fi
}

# The session to show afterwards: the one with the most agents
focus_session() {
  local snap="$1"
  jq -r '[.panes[] | select(.agent)] | group_by(.session) | max_by(length) | .[0].session // empty' "$snap"
}

do_restore() {
  local snap session created placeholder windows win_index panes existing reason focus count running="" restored=0
  snap="$(resolve_snapshot "${1:-}")" || return 1
  printf 'Restoring %s\n' "$snap" >&2

  # Agent sessions already running in this tmux server
  if tmux list-sessions >/dev/null 2>&1
  then
    running="$(snapshot_json | jq -r '.panes[].agent.id // empty')"
  fi

  # The tmux config may create sessions (main, bg) when the server starts
  run_tmux start-server

  while read -r session
  do
    created=1
    placeholder=""
    existing=""
    count=0
    if tmux has-session -t "=$session" 2>/dev/null
    then
      created=""
      placeholder="$(placeholder_window "$session")"
      existing="$(tmux list-windows -t "=$session" -F $'#{window_name}\t#{pane_current_path}')"
    fi
    windows="$(jq -c --arg s "$session" '[.panes[] | select(.session == $s)] | group_by(.window) | map(sort_by(.pane))' "$snap")"
    while read -r win_index
    do
      panes="$(jq -c ".[$win_index]" <<<"$windows")"
      # A session is only created once one of its windows needs restoring
      reason="$(skip_reason "$panes" "$existing" "$running")"
      if [[ -n "$reason" ]]
      then
        printf 'Skipping %s:%s (%s)\n' "$session" "$(jq -r '.[0].name' <<<"$panes")" "$reason" >&2
        continue
      fi
      restore_window "$session" "$panes" "$created"
      created=""
      count=$((count + 1))
    done < <(jq -r 'keys[]' <<<"$windows")
    if [[ -n "$placeholder" && $count -gt 0 ]]
    then
      run_tmux kill-window -t "$placeholder"
    fi
    restored=$((restored + count))
  done < <(jq -r '[.panes[].session] | unique[]' "$snap")

  printf 'Restored %s windows.\n' "$restored" >&2
  focus="$(focus_session "$snap")"
  if [[ -n "${AUTO:-}" ]]
  then
    # Started by the server itself: no client to switch
    return 0
  elif [[ -n "${TMUX:-}" && -n "$focus" ]]
  then
    # Run from inside tmux: bring the restored session into this client
    run_tmux switch-client -t "=$focus" 2>/dev/null || true
  elif [[ -n "$focus" ]]
  then
    printf 'Attach with: tmux attach -t %s\n' "$focus" >&2
  fi
}

# Run by the tmux config when a server starts: restore the last pre-boot
# snapshot, at most once per boot (config reloads and a server started
# again after `tmux kill-server` do nothing)
do_autorestore() {
  local boot marker log summary started
  boot="$(cat /proc/sys/kernel/random/boot_id)"
  marker="$STATE_DIR/restored-boot"
  log="$STATE_DIR/autorestore.log"

  if [[ "$(cat "$marker" 2>/dev/null)" == "$boot" ]]
  then
    return 0
  fi
  mkdir -p "$STATE_DIR" || return 1
  # Mark first: a failing restore must not retry on every server start
  printf '%s\n' "$boot" >"$marker" || return 1

  # Only a server that just started: a config reload into a server that
  # has been running for a while (Home Manager switches do that) is no
  # reason to restore anything
  started="$(tmux display-message -p '#{start_time}' 2>/dev/null || true)"
  if [[ -z "$started" || $(($(date +%s) - started)) -gt 60 ]]
  then
    return 0
  fi

  # Let the client that started the server create its session first
  sleep "${TMUX_AGENTS_AUTORESTORE_DELAY:-2}"

  printf '== %s\n' "$(date -Iseconds)" >>"$log"
  if AUTO=1 do_restore "" >>"$log" 2>&1
  then
    summary="$(grep -o 'Restored [0-9]* windows' "$log" | tail -n 1)"
    if [[ -n "$summary" && "$summary" != "Restored 0 windows" ]]
    then
      tmux display-message -d 5000 "tmux-agents: ${summary,} from before the reboot (log: $log)" 2>/dev/null || true
    fi
  else
    tmux display-message -d 5000 "tmux-agents: restore failed, see $log" 2>/dev/null || true
  fi
  return 0
}

main() {
  local action quiet="" snap=""
  DRY_RUN=""

  # Interactive shells point TMUX_TMPDIR at the runtime dir; systemd units don't
  if [[ -z "${TMUX:-}" && -z "${TMUX_TMPDIR:-}" && -S "${XDG_RUNTIME_DIR:-}/tmux-$(id -u)/default" ]]
  then
    export TMUX_TMPDIR="$XDG_RUNTIME_DIR"
  fi

  if [[ -z "${1:-}" ]]
  then
    usage >&2
    return 2
  fi

  action="$1"
  shift
  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      -n|--dry-run)
        DRY_RUN=1
        shift
        ;;
      -q|--quiet)
        quiet=1
        shift
        ;;
      -*)
        printf 'Unknown option: %s\n' "$1" >&2
        usage >&2
        return 2
        ;;
      *)
        snap="$1"
        shift
        ;;
    esac
  done

  case "$action" in
    save)
      do_save "$quiet"
      ;;
    restore)
      do_restore "$snap"
      ;;
    autorestore)
      do_autorestore
      ;;
    show)
      do_show "$snap"
      ;;
    list)
      do_list
      ;;
    -h|--help|help)
      usage
      ;;
    *)
      printf 'Unknown action: %s\n' "$action" >&2
      usage >&2
      return 2
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
