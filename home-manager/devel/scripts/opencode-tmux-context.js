// Runs the shared agent-tmux-context-hook (see agent-tmux-context-hook.sh):
// a placeholder tmux window name at startup, and a system-prompt nudge until
// the agent has named the window after its task.
import { spawnSync } from "node:child_process"

const hook = "@hook@"

const runHook = (event, cwd) => {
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

export const TmuxContextPlugin = async ({ directory }) => {
  if (!process.env.TMUX_PANE) {
    return {}
  }

  runHook("SessionStart", directory)

  return {
    "experimental.chat.system.transform": async (_input, output) => {
      const context = runHook("UserPromptSubmit", directory)
      if (context) {
        output.system.push(context)
      }
    },
  }
}
