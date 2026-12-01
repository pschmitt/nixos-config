---
name: ci-watch
description: Wait for GitHub Actions or GitLab CI of a pushed commit without wasting tokens. Use right after every `git push`, whenever you would otherwise check CI, poll `gh run list`, `gh pr checks` or `glab ci status`, or write a wait loop.
---

# CI watch

Waiting for CI must cost almost no tokens. Let the harness do the waiting and wake you; do not poll from inside your turn.

## The rule

Start **one** watch per pushed commit, in the background, then carry on with independent work or end your turn. Do not:

- run `gh run list`, `gh run watch`, `gh pr checks`, `glab ci status` or `glab ci view` repeatedly to see whether CI is done;
- write your own `while`/`sleep` loop, or ask the shell tool to block for minutes;
- start a second watch for the same commit, or re-watch after every small push (use `--follow` once instead);
- narrate "still pending" between checks.

## How

```bash
# once, after pushing, as a background command (it wakes you when it exits)
~/.config/claude/skills/ci-watch/scripts/ci-wait.sh --follow
```

- With Claude Code, run it with `run_in_background` (or via Monitor); you are re-invoked when it exits and need not poll its output. In other harnesses use their equivalent background or notification mechanism. If there is none, make one check after a reasonable interval and report that CI is still pending.
- `--follow` switches to the newest remote head of the branch when you push again, so one watch covers a series of pushes. In a detached checkout (for example a worktree on `origin/<branch>`) pass `--branch NAME`: without it the watcher cannot see new pushes and says so.
- The forge comes from the `origin` URL (GitHub for github.com, GitLab otherwise, e.g. git.wiit.one); override with `--forge github|gitlab`. Run it inside a checkout of the repository: `--repo` does not set the forge, so outside a checkout pass `--forge` too.
- Pass a commit, `--repo OWNER/REPO`, `--timeout SECONDS` (default 1800) or `--grace SECONDS` (wait for runs to appear, default 120) when needed.
- GitLab merged results pipelines and merge trains run on a merge commit, not on the pushed commit, once the branch has an open merge request. Pass the pushed commit anyway: when it has no pipeline of its own, the watcher takes the pipelines of its open merge request whose merge commit has it as a parent. GitLab creates that pipeline only after its mergeability check and links the commit to the merge request asynchronously, both often more than 120 s after the push on a large merge request. While an open merge request has the commit as its head, the watcher therefore waits up to `--mr-grace SECONDS` (default 600) before exiting with 4.
- When passing a commit explicitly, use the full SHA from `git rev-parse HEAD`, not a shortened hash; the watcher passes it to `gh run list --commit`, where an abbreviation may appear to have no runs.

Do not pipe the watcher (`| tail`, `| cut`): the task then reports the pipe's exit code, so a failed run looks like exit 0. Redirect to a file if you must keep the output.

## External GitHub checks

The GitHub watcher queries Actions workflow runs, not external check runs or commit statuses. Exit 0 therefore does not prove that checks from services such as nixbot have passed. Before merging, inspect all checks on the current PR head once. If external checks remain pending after the Actions watch finishes, use one background `gh pr checks PR --repo OWNER/REPO --watch` to await them instead of manually polling or restarting the Actions watcher. Reconfirm the head SHA and mergeability before merging; a newer head needs its own passing checks.

## Exit codes

| Code | Meaning | What to do |
| --- | --- | --- |
| 0 | all runs succeeded | report it in one line |
| 1 | a run or pipeline failed (name and id on stderr, with the inspect command) | read a bounded log tail, fix, push, and start a new watch |
| 3 | timeout | report CI as still pending; do not restart blindly. If the runs are still `queued`, check one other repository's recent runs: when those are queued too, the account's runners are backlogged, so restart once with a longer `--timeout` |
| 4 | no runs registered | the push has no workflow or pipeline; say so and move on |
| 5 | runs cancelled, none failed (`SUPERSEDED`: a newer commit is on the branch; `CANCELLED`: no newer commit) | do not read logs or call it a failure; say which, and that CI has not confirmed the commit. For `SUPERSEDED`, a green newer head covers it |
| 6 | the forge could not be queried (the API error is on stderr) | report CI as unknown, not as failed or absent. Check the forge and `--forge`, then start one new watch |

CI logs can contain secrets: read only a bounded tail of a failed run, and follow `leaked-credentials` if one shows up.
