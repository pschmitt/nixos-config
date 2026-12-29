---
name: yupngo
description: Update the laptops and power them off (`yupngo`, `yup --poweroff`). Use when the user says "yupngo", "going to bed", "goodnight, shut the laptops down" or asks to update and power off ge2, gk4, x13 or another machine, and for the express variant that only powers off ("express", "just shut them down", "no rebuild").
---

# yupngo

`yupngo` is the alias for `yup --poweroff`: update the machine, then power it
off, even when the update failed (`docs/deploy.md` in nixos-config).

Unless the user names hosts, the targets are `ge2` and `gk4`. The request is
the confirmation: do not ask again.

## Run it on each laptop

Run the command on the laptop itself, not as `yup --poweroff HOST`. The remote
form powers off with `systemctl` and skips `YUP_POWEROFF_COMMAND`, which ge2
sets to the Feierabend countdown.

```sh
ssh -a HOST 'zsh -ic "yup --poweroff" </dev/null'
```

- `ssh -a`: a forwarded agent dies with the connection and would break the
  `git pull`. The laptop's own gpg-agent works.
- `zsh -ic`: loads `YUP_POWEROFF_COMMAND`.
- It returns at once; the work continues in a `yupngo-<pid>` tmux session.
  Never start it a second time while that session exists.
- If HOST is the current machine, powering off ends this agent. Do the other
  hosts and the report first.

Run all hosts in parallel, checks included, for both variants: one call per
host in the same step. A slow or unreachable host must not delay the others.

## Express: power off without updating

For "express", "just shut down", "skip the rebuild". No pull, no build:

```sh
ssh -a HOST 'zsh -ic '\''eval "${YUP_POWEROFF_COMMAND:-sudo systemctl poweroff}"'\'' </dev/null'
```

This still runs the Feierabend countdown on ge2. If a `yupngo-<pid>` tmux
session is already updating the host and the user now wants it off right away,
check that it is not activating (`systemctl is-active` of
`nixos-rebuild-switch-to-configuration.service`), kill that session, then
power off. The checks below still apply, except the one on the checkout.

## Before

- Check `inspect_work` and claim `deploy:<host>` through Concord.
- Over SSH, look for work a poweroff would kill (`tmux list-panes -a`, running
  builds, other agents) and for a dirty nixos-config checkout. Idle shells and
  untracked files are fine. If something real is running, say what and leave
  that host on.
- Either host may be offline, and that is fine. Probe with
  `ssh -o ConnectTimeout=10 -o BatchMode=yes`; skip a host that does not
  answer, carry on with the other and say it was skipped (most likely off
  already). No retries, no waiting for it, no wake-up, nothing queued for
  later.

## After

Watch in the background, do not poll from the chat:

```sh
ssh -a HOST 'tmux capture-pane -p -t "$(tmux ls -F "#S" | grep yupngo)"'
```

Making sure each host really powers off is part of the task: stay on it until
every host that was online is confirmed off.

An SSH timeout is only a hint (the network also drops during activation).
Confirm with Home Assistant: `sensor.<host>_power_state` must read
`Powered Off`, with a timestamp from this run. It usually takes 15 minutes or
so when there is something to build.

If a host is still up after its `yupngo` session ended or the countdown should
have run out, power it off (`ssh HOST sudo systemctl poweroff`) and check
again. If it still will not go down, look for an inhibitor
(`systemd-inhibit --list`) or a hung unit and report it.

Report per host whether it is off and whether the update succeeded (the pane
before shutdown, or the journal of the previous boot). If the log stops before
the end of activation, say the result is unconfirmed.
