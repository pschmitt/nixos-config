---
name: agent-move
description: >-
  Move the running agent conversation (Claude Code or Codex) to another host
  and resume it there with its full context. Use when the user says "move
  this session to <host>", "continue this on fnuc", "I need to shut down this
  laptop but keep the conversation", or wants to resume a session on a
  different machine. Not for same-host handoffs (see `handoff`) or summaries
  of old work (see `resume-work`).
---

# Agent move

Copies the session transcript to the same path on the target host and runs
`claude --resume <id>` (or `codex resume <id>`) in a new tmux window there.
The conversation context is kept in full; nothing is summarised.

## What moves and what does not

- Moves: the transcript (`projects/<cwd-encoded>/<id>.jsonl`, plus the
  `<id>/` directory with subagent and tool-result files).
- Memories move through ai-memory (step 4), which is shared between hosts.
  `--copy-memory` also merges the project's file-based auto-memory
  (`projects/<cwd-encoded>/memory/`) into the target's, as a fallback when
  ai-memory is down: the newer copy of each file wins and nothing is deleted.
  If both hosts added memories, check `MEMORY.md` on the target.
- Auto-resume: the script leaves a marker in
  `~/.local/state/tmux-agents/moved/<id>` on the source host. After a reboot,
  `tmux-agents` restore then types the resume command behind a "moved" note
  without Enter, instead of resuming a second live copy. Moving a session back
  clears the marker on that host.
- Moves on request: other paths the conversation depends on (working folders,
  backups, clones under `~/.cache/agents/`) with `--with PATH`, to the same
  absolute path. The session's scratchpad goes along automatically.
- Does not move: uncommitted files, running processes and background tasks,
  shell state, loops and cron jobs, MCP server state, the prompt cache
  (the first turn after resuming is slower and costlier).
- The working directory must exist at the **same absolute path** on the
  target, because Claude encodes the cwd into the project folder name.

## Procedure

1. Pick the target host (see `brkn-infra`); never the current host.
2. Get the session id: `$CLAUDE_CODE_SESSION_ID` for Claude Code. For Codex,
   use the id from the rollout file name under `~/.codex/sessions/`.
3. Make the work reachable on the target: commit and push (a WIP commit is
   fine) or rsync the tree. Pull it on the target before resuming.
4. Migrate the memories through ai-memory, the primary path (it is shared
   between hosts): read the project's auto-memory (`MEMORY.md` and the files
   it lists) and save each one that matters for the work as an ai-memory page
   (`memory_write_page`, or `memory_write_pages_batch` for several; project
   scope, feedback and rules under `_rules/`, gotchas under `gotchas/`).
   Check with `memory_query` that they are found. The file copy below is only
   the fallback (`--copy-memory`). On the target, `memory_query` before relying on a rule you
   remember from the old host.
5. Stop anything that must not run twice: `ScheduleWakeup` with `stop: true`
   or `CronDelete` for loops, and background jobs.
6. Dry-run, then run:

   ```bash
   scripts/agent-move.sh --dry-run SESSION_ID TARGET_HOST
   scripts/agent-move.sh SESSION_ID TARGET_HOST          # Claude Code
   scripts/agent-move.sh --with ~/Backups/work/TICKET-x SESSION_ID TARGET_HOST
   scripts/agent-move.sh --agent codex SESSION_ID TARGET_HOST
   ```

   `--no-launch` only copies and prints the resume command.
7. Tell the user the tmux window name on the target, and stop working in the
   source session: two live copies of one session diverge.

## Pitfalls

- A session that is still open on the source keeps appending to its own
  file. Copy at a quiet point (end of your turn) and do not keep talking in
  the original afterwards.
- `claude --resume` on the target needs the same `CLAUDE_CONFIG_DIR`
  layout. The script assumes the same config path on both hosts.
- If the target is offline or has no tmux server, use `--no-launch` and
  resume by hand.
- Work-profile sessions live under `~/.config/claude-work`; run the script
  with `CLAUDE_CONFIG_DIR` set to that directory (inside such a session it
  already is). The resume command on the target gets the same value.
- Before moving, list what the conversation relies on outside the repository
  (paths in the PROTOCOL, scratch scripts, local config it edited) and pass
  each with `--with`. Credentials files (`~/.config/ipmi`, kubeconfigs) only
  when the work needs them there, and say so to the user.
