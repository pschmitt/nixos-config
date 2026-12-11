---
name: follow-along
description: Open the live log of whatever long-running work is going on (an rworker job, a build, a deploy, a phone upgrade, a CI run, a service's journal) in a tmux pane below the agent's own pane, so the user can watch it. Use when the user asks where to follow along, how to watch progress or what is happening right now, and on your own whenever you start work that runs for more than a few minutes in the background.
---

# Follow along

The user should not have to ask where to look. When work runs in the
background for more than a few minutes, put its live log in a pane right
below the agent's pane, and tell the user it is there.

## Open the pane

Split the agent's own pane (`$TMUX_PANE`), never whatever pane has focus,
and keep the focus where it is (`-d`):

```sh
tmux split-window -v -d -l 35% -t "$TMUX_PANE" -P -F '#{pane_id}' \
  "CMD; echo '[log ended, press enter]'; read -r _"
```

- It prints the new pane's id: keep it, to reuse or close that pane later.
- Name it: `tmux select-pane -t PANE -T 'follow: WHAT'`.
- The trailing `read` keeps the pane open after the log ends, so the user
  can read the last lines. Do not kill a pane the user may still read.
- Outside tmux (`$TMUX_PANE` empty), say so and give the command to run
  instead.
- One follow pane per agent: for the next piece of work, replace the
  command in the same pane (`tmux respawn-pane -k -t PANE "CMD"`) instead of
  stacking splits.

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
