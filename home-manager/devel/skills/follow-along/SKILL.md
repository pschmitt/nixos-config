---
name: follow-along
description: Open the live log of whatever long-running work is going on (an rworker job, a build, a deploy, a phone upgrade, a CI run, a service's journal) in a tmux pane below the agent's own pane, so the user can watch it. Use when the user asks where to follow along, how to watch progress or what is happening right now, and on your own whenever you start work that runs for more than a few minutes in the background.
---

# Follow along

The user should not have to ask where to look. When work runs in the
background for more than a few minutes, put its live log in a pane right
below the agent's pane, and tell the user it is there.

## Lifecycle: one pane per agent

Each agent owns at most one follow pane, tagged with the tmux pane option
`@follow_owner` set to its own `$TMUX_PANE`. Reuse it; never stack splits.

1. **Find yours** before opening one:

   ```sh
   follow=$(tmux list-panes -t "$TMUX_PANE" -F '#{pane_id} #{@follow_owner}' |
     awk -v me="$TMUX_PANE" '$2 == me { print $1; exit }')
   ```

2. **Reuse** it for the next piece of work, replacing what runs there:
   `tmux respawn-pane -k -t "$follow" "CMD; echo '[log ended]'; read -r _"`
   and rename it (`tmux select-pane -t "$follow" -T 'follow: WHAT'`).
3. **Otherwise open** one below the agent's own pane (never the focused
   pane) and keep the focus where it is (`-d`), then tag it:

   ```sh
   follow=$(tmux split-window -v -d -l 35% -t "$TMUX_PANE" -P -F '#{pane_id}' \
     "CMD; echo '[log ended]'; read -r _")
   tmux set-option -p -t "$follow" @follow_owner "$TMUX_PANE"
   tmux select-pane -t "$follow" -T 'follow: WHAT'
   ```

4. **Close** it when the task it followed is done and verified (the
   conversation's work, not every single job inside it):
   `tmux kill-pane -t "$follow"`. Close only your own pane, never one whose
   `@follow_owner` is another agent's.

- If the user closes the pane, do not reopen it for the same work.
- Only for work that runs for minutes; a 30-second command gets no pane.
- The trailing `read` keeps the last lines readable after the log ends,
  until the agent reuses or closes the pane.
- Outside tmux (`$TMUX_PANE` empty), say so and give the command to run
  instead.

## What to run in it

Follow the log of the work itself, in its own tool's live mode:

| Work | Command |
|---|---|
| rworker job | `rworker logs -f WORKER JOB` (all of yours: `rworker logs -f --agent-id ID`) |
| Background shell task of the agent | `tail -f OUTPUT_FILE` (the task's output file) |
| Nix build here | `nix build -L ... 2>&1 \| tee LOG`, then `tail -f LOG` |
| Phone upgrade (nixpp) | `ssh HOST nixpp logs -f` |
| Phone screen or logcat | `adb -s SERIAL logcat -v brief TAG:I '*:S'` |
| systemd service / deploy | `ssh HOST journalctl -fu UNIT` |
| GitHub Actions | `gh run watch RUN_ID` |
| Circus build | `watch -n 30 circusctl --json builds list --job-name JOB` (no live log in circusctl) |

Never put credentials on the command line of the pane, and pick filters
that do not print secrets (`secret-hygiene`). Do not show ADB serials in
the pane title.

## Tell the user

In the reply, say that the log runs in the pane below and what it shows,
for example: "The build log runs in the pane below (rworker job
`job-5e0KOqBQ`)."
