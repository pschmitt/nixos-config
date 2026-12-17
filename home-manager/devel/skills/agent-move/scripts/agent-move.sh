#!/usr/bin/env bash
# Copy a Claude Code or Codex session transcript to another host and resume
# it there in a tmux window.
#
# Usage: agent-move.sh [--agent claude|codex] [--dry-run] [--no-launch]
#                      [--with PATH]... SESSION_ID TARGET_HOST
#
# --with PATH  also rsync PATH (file or directory) to the same absolute path on
#              the target, e.g. a working folder outside the repository. The
#              session's scratchpad directory is added automatically.
# --copy-memory  also merge the project's file-based auto-memory into the
#              target's (fallback: migrate memories through ai-memory first).
#
# After a move, a marker in ~/.local/state/tmux-agents/moved/<id> keeps
# tmux-agents from auto-resuming the session here after a reboot.
set -euo pipefail

agent=claude
dry_run=0
launch=1
extra=()
copy_memory=0

while [[ $# -gt 0 ]]
do
  case "$1" in
    --agent) agent="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    --no-launch) launch=0; shift ;;
    --copy-memory) copy_memory=1; shift ;;
    --with) extra+=("$(realpath -m "$2")"); shift 2 ;;
    --) shift; break ;;
    -*) echo "Unknown option: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done

if [[ $# -ne 2 ]]
then
  echo "Usage: ${0##*/} [--agent claude|codex] [--dry-run] [--no-launch] [--copy-memory] [--with PATH]... SESSION_ID TARGET_HOST" >&2
  exit 2
fi

session="$1"
target="$2"

if [[ "$target" == "$(hostname)" ]]
then
  echo "Refusing to move a session to the host it is already on." >&2
  exit 1
fi

run() {
  if [[ "$dry_run" == 1 ]]
  then
    printf '+ %q ' "$@"
    echo
  else
    "$@"
  fi
}

case "$agent" in
  claude)
    root="${CLAUDE_CONFIG_DIR:-$HOME/.config/claude}"
    transcript="$(compgen -G "$root/projects/*/$session.jsonl" | head -n1 || true)"
    ;;
  codex)
    root="${CODEX_HOME:-$HOME/.codex}"
    transcript="$(compgen -G "$root/sessions/*/*/*/rollout-*-$session.jsonl" | head -n1 || true)"
    ;;
  *)
    echo "Unknown agent: $agent" >&2
    exit 2
    ;;
esac

if [[ -z "$transcript" ]]
then
  echo "No $agent transcript found for session $session under $root" >&2
  exit 1
fi

# first(...) stops reading early; "jq | head" dies of SIGPIPE under pipefail on long transcripts.
cwd="$(jq -rn 'first(inputs | select(.cwd != null) | .cwd)' "$transcript")"
if [[ -z "$cwd" ]]
then
  echo "Could not determine the session's working directory" >&2
  exit 1
fi

echo "Transcript: $transcript"
echo "Working dir: $cwd"

# The cwd must exist on the target, otherwise --resume cannot find the project.
if ! ssh "$target" test -d "$cwd"
then
  echo "Target $target has no $cwd. Clone or sync the repository first." >&2
  exit 1
fi

# Warn about uncommitted work: the transcript does not carry the files.
if git -C "$cwd" rev-parse --git-dir >/dev/null 2>&1
then
  if [[ -n "$(git -C "$cwd" status --porcelain)" ]]
  then
    echo "WARNING: $cwd has uncommitted changes on this host; they are NOT moved." >&2
    echo "         Commit/push them (or rsync the tree) before resuming on $target." >&2
  fi
  echo "Local HEAD: $(git -C "$cwd" rev-parse --short HEAD) ($(git -C "$cwd" rev-parse --abbrev-ref HEAD))"
fi

# Transcript plus the per-session directory (subagents, tool results).
rel="${transcript#"$root"/}"
run ssh "$target" mkdir -p "$root/$(dirname "$rel")"
run rsync -a "$transcript" "$target:$root/$rel"

sessiondir="${transcript%.jsonl}"
if [[ "$agent" == claude && -d "$sessiondir" ]]
then
  run rsync -a "$sessiondir/" "$target:$root/${rel%.jsonl}/"
fi

# File-based auto-memory of the project (projects/<cwd-encoded>/memory/), only
# with --copy-memory: memories normally move through ai-memory (shared between
# hosts). --update keeps whichever file is newer, nothing is deleted there.
memdir="$(dirname "$transcript")/memory"
if [[ "$copy_memory" == 1 && "$agent" == claude && -d "$memdir" ]]
then
  echo "Memory: $memdir"
  run ssh "$target" mkdir -p "$root/$(dirname "$rel")/memory"
  run rsync -a --update "$memdir/" "$target:$root/$(dirname "$rel")/memory/"
fi

# The scratchpad (/tmp/claude-<uid>/s/<id>) is named in the transcript; files
# the conversation refers to there keep working at the same path.
if [[ "$agent" == claude ]]
then
  scratch="$(grep -m1 -oE "/tmp/claude-$(id -u)/s/[0-9a-z]+/scratchpad" "$transcript" | sed -n 1p || true)"
  if [[ -n "$scratch" && -d "$scratch" ]]
  then
    extra+=("$scratch")
  fi
fi

for p in "${extra[@]}"
do
  if [[ ! -e "$p" ]]
  then
    echo "WARNING: --with $p does not exist here, skipped." >&2
    continue
  fi
  echo "Extra: $p"
  run ssh "$target" mkdir -p "$(dirname "$p")"
  if [[ -d "$p" ]]
  then
    run rsync -a "$p/" "$target:$p/"
  else
    run rsync -a "$p" "$target:$p"
  fi
done

# Keep tmux-agents on this host from auto-resuming the session after a reboot,
# and clear a marker on the target left by an earlier move away from it.
markers="${XDG_STATE_HOME:-$HOME/.local/state}/tmux-agents/moved"
run mkdir -p "$markers"
if [[ "$dry_run" == 1 ]]
then
  echo "+ echo 'to $target at <now>' > $markers/$session"
else
  printf 'to %s at %s\n' "$target" "$(date -Iseconds)" >"$markers/$session"
fi
run ssh "$target" rm -f "$markers/$session"

if [[ "$launch" == 0 ]]
then
  case "$agent" in
    claude) echo "Copied. Resume on $target with: cd '$cwd' && CLAUDE_CONFIG_DIR='$root' claude --resume $session" ;;
    codex) echo "Copied. Resume on $target with: cd '$cwd' && CODEX_HOME='$root' codex resume $session" ;;
  esac
  exit 0
fi

case "$agent" in
  # Pass the config dir: a work-profile session is not found under the default one.
  claude) resume_cmd="CLAUDE_CONFIG_DIR=$root claude --resume $session" ;;
  codex) resume_cmd="CODEX_HOME=$root codex resume $session" ;;
esac

run ssh "$target" \
  "tmux new-window -c '$cwd' -n 'moved-${session:0:8}' '$resume_cmd'"
echo "Resumed on $target in a new tmux window (moved-${session:0:8})."
