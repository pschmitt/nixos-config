// Runs the shared agent-tmux-context-hook (see agent-tmux-context-hook.sh):
// a placeholder tmux window name at startup, and a nudge until the agent has
// named the window after its task.
//
// This is a TUI plugin on purpose: it runs in the terminal process that owns
// the tmux pane, so $TMUX_PANE is the right one. A server plugin runs in the
// shared opencode service and would see the wrong (or no) pane.
import { spawnSync } from "node:child_process"

const hook = "@hook@"
const key = "tmux-window"

const runHook = (event: string, cwd?: string): string => {
  const result = spawnSync(hook, [], {
    input: JSON.stringify({ hook_event_name: event, cwd }),
    encoding: "utf8",
    timeout: 5000,
  })
  if (result.status !== 0 || !result.stdout) {
    return ""
  }
  try {
    return JSON.parse(result.stdout).hookSpecificOutput?.additionalContext ?? ""
  } catch {
    return ""
  }
}

export default {
  id: "tmux-context",
  setup(context: any) {
    if (!process.env.TMUX_PANE) {
      return
    }

    const cwd = context.location?.directory ?? context.data.location.default()?.directory
    runHook("SessionStart", cwd)

    // Every TUI receives the events of every session: only act on the session
    // this TUI is showing.
    const stop = context.data.on("session.execution.started", async (event: any) => {
      const sessionID = event?.data?.sessionID
      const route = context.ui.router.current()
      if (!sessionID || route?.type !== "session" || route.sessionID !== sessionID) {
        return
      }
      const nudge = runHook("UserPromptSubmit", cwd)
      try {
        if (nudge) {
          await context.client.session.instructions.entry.put({ sessionID, key, value: nudge })
        } else {
          await context.client.session.instructions.entry.remove({ sessionID, key })
        }
      } catch {
        // Best effort: a missing nudge only means the window keeps its placeholder name.
      }
    })
    return () => stop()
  },
}
