---
name: git-commit
description: Create git commits safely when other agents may share the same checkout and git index. Use before every git commit (including amend, revert, cherry-pick and lock-file bumps), before staging with git add or git rm, and when a commit picked up or left behind changes it should not have.
---

# Git commit

Several agents often work in one checkout (for example `nixos-config`) and so
share one git index. Whatever is staged when someone runs `git commit` goes
into that commit. A file you stage and leave staged can end up in another
agent's commit, and theirs in yours.

## Commit only your own paths

- Commit by explicit path: `git commit -m "..." -- <path>...`. With paths,
  git commits exactly those paths as they are in the working tree and leaves
  everything else in the index alone, staged or not.
- A path is only yours if nobody else had changed it before you did: the
  commit takes the whole file as it is in the working tree, other agents'
  edits included. Check `git status --short` before you start editing, and
  again before committing; if a path you are about to change (typically
  `flake.lock`, which every lock bump rewrites) already shows as modified,
  ask its owner through Concord first, or build the commit from `HEAD`'s
  version of the file plus only your change (for a lock bump: `jq` the one
  input's node into `git show --no-textconv HEAD:flake.lock`) and commit it
  through a temporary index (`GIT_INDEX_FILE`, `git commit-tree -S`), leaving
  their working copy alone. On 2026-11-29 a `bump my privates` commit by path
  pushed another agent's half-finished lock edits.
- Name deleted and renamed files too: `git rm <path>` followed by
  `git commit -- <path>`, or for a rename both the old and the new path.
- A new file must be known to git first: `git add <file>` (or `git add -N`),
  then commit it by path.
- Do not stage now and commit later. Stage right before the commit, in the
  same step, so nothing of yours sits in the shared index.
- Never `git add -A`, `git add .`, `git commit -a` or a bare `git commit` in a
  shared checkout.
- Before committing, `git diff --cached --stat` shows what is staged. Leave
  staged files that are not yours alone; do not unstage or commit them.
- Afterwards, `git show --stat HEAD` must list exactly your files. If one is
  missing, look for it in recent commits (`git log --oneline -3 -- <path>`):
  another agent may have committed it. Say so in your report.

## Before and after

- Get up to date first: `git pull --rebase --autostash`. If another agent is
  in the middle of a rebase or merge (`git status`), wait and ask it through
  Concord instead of continuing it.
- Signed commits and tags: load the `gpg-signing` skill first. Never sign
  through an interactive pinentry and never disable signing.
- Pre-commit hooks run on the commit. Do not bypass them with `--no-verify`;
  fix the cause (in `nixos-config`: `just dev-hooks` when the hook binary is
  missing).
- In a linked worktree, verify `core.hooksPath` resolves to real hooks before
  committing. A relative `.git/hooks` can silently skip them because `.git`
  is a file there. Scope an absolute existing hook directory to the Git
  command (`git -c core.hooksPath=/absolute/common/git/hooks commit ...`),
  and make the repository's generated pre-commit configuration available in
  that worktree. Run checks from the worktree root so relative linter
  configuration paths resolve. Do not bypass missing configuration or hooks.
- Push right after committing. If the push is rejected, pull with rebase and
  push again; never force-push the default branch.

## Message

- Follow the style in `git log` of the repository: a short summary line, a
  body for the why when it is not obvious.
- End with the attribution lines that the harness gives for commits.
- Repository rules come first, for example `bump my privates` for the
  private-input lock bump in `nixos-config`.
