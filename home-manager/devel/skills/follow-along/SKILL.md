---
name: follow-along
description: Open the live log of whatever long-running work is going on (an rworker job, a build, a deploy, a phone upgrade, a CI run, a service's journal) in a tmux pane below the agent's own pane, so the user can watch it. Use when the user asks where to follow along, how to watch progress or what is happening right now, and on your own whenever you start work that runs for more than a few minutes in the background.
---

# Follow along

The user should not have to ask where to look. When work runs in the
background for more than a few minutes, put its live log in a pane right
below the agent's pane, and tell the user it is there.

**Open the panel in the same step that starts the work**, not afterwards and
not only when asked: the `rworker start`, the background build, the
`nixpp upgrade`, the deploy. Agents forget this mid-task; `tmux-harness hook`
reminds you once per turn when you start such work without a panel.

## Lifecycle: one panel per kind

Each agent owns at most one follow pane of each kind, a *panel*: tagged with the tmux
pane option `@follow_owner` (its own `$TMUX_PANE`), so the TermuxPP Chat
View shows it too (a floating button that opens the live log). Open, reuse
and close it with `tmux-harness panel`, never with your own `split-window`:

1. **Open or reuse** it for a piece of work:

   ```sh
   tmux-harness panel open --title 'WHAT' -- CMD
   ```

   It splits below your pane without taking the focus, or, when you
   already have a panel, replaces what runs there. The pane stays after
   the command ends (`remain-on-exit`), so the last lines and the exit
   status stay visible until you reuse or close it; no `read` tail needed.
2. **Close** it when the task it followed is done and verified (the
   conversation's work, not every single job inside it):
   `tmux-harness panel close`. It only ever closes your own panel.

- If the user closes the panel, do not reopen it for the same work.
- `tmux-harnessd` closes what you forget: finished panels after 5 minutes
  (with a progress panel also the log that was open then), failed ones and
  those without new output after an hour, and those of an agent that is gone.
  Still close yours yourself, and end a progress panel with
  `panel progress done`: one left at a running step stays.
- Only for work that runs for minutes; a 30-second command gets no panel.
- `CMD` runs through the shell: quote it as one argument when it has
  pipes or `&&` (`-- 'nix build -L .#x 2>&1 | tee LOG'`).
- Outside tmux (`$TMUX_PANE` empty), say so and give the command to run
  instead.

## Other kinds

Besides a log, a panel can show something the phone draws natively (the
pane shows the same on the laptop). Each kind is one panel of its own,
reused like the log panel:

| Kind | Command | Use it for |
|---|---|---|
| progress | `tmux-harness panel progress --title T --steps 'Build' 'Push' 'Deploy' 'Verify'`, then `panel progress next` (or `set N [--label X]`), finally `panel progress done` | multi-step work: the user sees "Step 3 of 4" and the time left instead of scrolling a log |
| diff | `tmux-harness panel diff [--title T] [-- GIT-DIFF-ARGS]` | a change you want the user to look at before you commit it |
| file | `tmux-harness panel file PATH[:LINE] [--title T]` | the place in a file you are talking about |
| image | `tmux-harness panel image PATH [--title T]` | a screenshot or rendered picture |

`panel close --kind K` closes one kind, `--kind all` every panel of yours.
For a deploy or a long build, a progress panel plus the log panel is a good
pair: the steps at a glance, the log for detail.

## What to run in a log panel

Follow the log of the work itself, in its own tool's live mode:

| Work | Command |
|---|---|
| rworker job | `rworker logs -f WORKER JOB` (all of yours: `rworker logs -f --agent-id ID`; never without a filter: that follows everybody's workers and never goes quiet) |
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

In the reply, say that the log runs in the panel below (in the Chat View: the
floating terminal button) and what it shows, for example: "The build log runs
in the panel below (rworker job `job-5e0KOqBQ`)."
