---
name: tts
description: Speak a short message out loud on the user's desk computer to grab their attention (text-to-speech through Home Assistant Cloud). Use when the user asks to be alerted, called or pinged by voice, when a long task they are waiting on finishes or is blocked and they allowed spoken alerts, or when testing TTS, the soundboard or the Walker TTS menu.
---

# TTS

Spoken alerts are loud and intrusive. Speak only when the user asked for it or
allowed it for the current task ("feel free to trigger TTS", "ping me when it is
done"); otherwise use Signal (`signal-notify` skill). When the user says not to,
stop at once and do not run any TTS command, not even as a test.

## Pick the machine

The voice has to come out where the user sits. Never speak on a server or
the host the agent runs on unless that is the user's desk.

1. Find the desk computers (laptops) in the private `brkn-infra` skill. They
   may be off; skip those that do not answer within a few seconds.
2. On each, look for an unlocked graphical session:
   `loginctl list-sessions --no-legend`, then
   `loginctl show-session ID -p Type -p LockedHint` per session. The user is at
   the machine whose `wayland` session has `LockedHint=no`. If all are locked
   or off, the user is away: send a Signal message instead.
3. Check the meeting state there: `ms-teams in-a-meeting` exits 0 and prints
   `Currently attending a meeting` during a call. In a meeting, prefer Signal
   unless the user asked to be interrupted.
4. `pactl get-sink-mute @DEFAULT_SINK@` saying `Mute: yes` means nobody will
   hear it: use Signal.

## Speak

Run it on that machine (over SSH unless you are on it; never SSH to yourself):

```bash
f=$(ha-tts --lang en "Claude: the deploy finished.") && pw-play "$f"; rm -f "$f"
```

- `ha-tts [--lang LANG] [--gender m|f] [--voice VOICE] TEXT` fetches Home
  Assistant Cloud TTS and prints the MP3 path; it reads the HA server and
  token from the sops-nix secret files itself. `--lang de` for German.
- Keep it to one short sentence, and name yourself and the topic so the user
  knows which agent is talking.
- Put the text in single quotes or a variable; it goes through the remote shell.
- `pw-play --volume 0` checks the whole path silently.

Never use `soundboard tts`, `soundboard::tts` or the Walker `,` menu for an
alert: those play into the meeting microphone, so meeting participants would
hear it. The zsh `tts` function (local speakers) also works, but needs zsh.
