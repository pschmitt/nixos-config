---
name: merge-prs
description: Review and merge GitHub pull requests, by default Renovate and Dependabot dependency updates, fixing what the bump breaks. Works in two modes - a bulk sweep of all open bot PRs across the user's repositories, or a focused review of a single PR or repository when given a link. Use for backlog-clearing, "review/merge this PR", or "merge the renovate PRs"; use github-notifications for ordinary inbox triage.
---

# Review and merge pull requests

Use this skill when the user asks to review or merge pull requests. For inbox triage and notification state, work together with `github-notifications`. Unless told otherwise, the target is bot PRs: Renovate, Dependabot and `pschmitt-bot` (the nix-update PRs "chore: update <pkg> from X to Y" in nixos-config), and the goal is to get them merged, not only reviewed: if a bump needs a fix to pass, make the fix. Honor explicit exclusions such as a named repository.

## Modes

- **Bulk:** no link given ("clear the renovate PRs", "merge the dependency updates"). Build the inventory described below and work through every PR in scope.
- **Focused:** the user gives a PR, repository or issue link. Review only that target, in more depth: read the full diff, upstream release notes and the discussion, and report a clear recommendation. A focused request on a non-bot PR is a review unless the user asks for a merge.
- **Merge intent:** in repositories owned by the user's personal account (`pschmitt/*`), merge qualifying bot PRs by default; the request to review or merge them is the authorization. For human-authored PRs, or when the user only asked to "look at" or "review", stop at a recommendation and do not merge or submit a GitHub review.
- **Standing auto-merge policy:** when the user names packages, images, or dependencies and says their updates should auto-merge, treat that as an ongoing policy request for future updates, not only permission to merge the current PRs. In repositories they own, configure the existing Renovate, Dependabot, or repository workflow for those exact targets. Preserve any update-type limits the user gave; if they gave none, apply the policy to all upgrades of those targets. If they ask for all self-owned packages, select them by package maintainer or source-owner metadata; do not treat every file under a package directory as self-owned. Keep required CI, approvals, and branch protection in force, and verify the policy is durable after implementation. Merge current qualifying PRs under the same rules above.
- **Archived repositories are always ignored.** Archived repositories (`isArchived`) are read-only: leave their PRs alone in every mode, bulk or focused, even when the request names them or says to merge them, for example "configure Renovate -> merge". Do not review them, do not merge them, never unarchive a repository to make a PR actionable, and do not count them as work. Filter them out of the inventory first (`gh api repos/OWNER/REPO -q .archived`, or `isArchived` in a search) and give them one short "skipped, archived" line in the report; if the user wants one of them handled, they unarchive it or say so explicitly.
- **Organization and third-party repositories:** never merge in repositories under an organization or any owner other than the user's personal account (for example zinit, wiit, pykeepass) without the user's explicit consent for that repository, organization or PR. A generic "merge the renovate PRs" does not cover them. Listing, reviewing, fixing-in-a-branch proposals and recommendations are fine; report them as "ready to merge, awaiting your OK" and ask. Consent given for one organization or run does not carry over to another.

## Inventory (bulk mode)

- Use `gh` and GitHub's API as the source of truth. Notifications are an entry point, not a complete inventory. Also enumerate open bot PRs (Renovate, Dependabot, `pschmitt-bot`) in the requested account or repository set, including PRs without unread notifications. [`scripts/bot-prs.sh`](scripts/bot-prs.sh) `[OWNER]` does this for these authors plus `github-actions[bot]` (flake.lock bumps, but also fork syncs: check the title) and drops archived repositories; otherwise use `gh search prs --owner <owner> --state open --limit 1000 --json repository,number,title,author,url` and filter bot authors after fetching results; partition the search if it reaches GitHub's result cap.
- Capture repository, PR number, title, author, notification reason and unread state; group duplicate threads by PR. Reconcile the inventory against the reviewed, merged, blocked, excluded and already-closed PRs before reporting.
- If the scope is a user's projects, identify the relevant repositories from GitHub metadata and recent notification history. Skip archived repositories entirely (check `isArchived`; `gh search prs` can return their PRs): do not review or merge their PRs, never unarchive a repository to make a PR actionable, and mention them at most as a short "skipped, archived" line in the report.

## Review

- Identify bot PRs by author (`renovate[bot]`, `dependabot[bot]`, `pschmitt-bot`) and confirm the actual files; never go by title alone. Inspect head and base, reviews, merge state, draft state and current checks.
- Review what the dependency does and whether the bump is compatible. Look for major-version or pre-release changes, release notes, changed runtime behavior, lockfile drift, generated assets, workflow/security changes, and related PRs that supersede or conflict with it. Dependabot security-advisory PRs get priority.
- Workflow-only updates are reviewed for what they execute and publish, but are not held for being workflow changes. If the GitHub token lacks the `workflow` scope, leave such PRs open and report that exact blocker; do not switch credentials or try another push path.
- CI is evidence, not the whole review. Use relevant passing tests/builds plus the diff and upstream context. Queued or inconclusive checks: wait or re-check before deciding.
- **No CI:** a repository without checks (for example Android apps like keywatch) is not a reason to skip its bot PRs. Verify the bump yourself: run the project's normal build and tests on `rofl-13` in `~/build/<project>` (for Android, the Gradle build and unit tests; for Nix, an evaluation or build), and merge when they pass. Group several bumps from the same repo into one verification run where practical (apply them on a scratch branch or test each head). If a bump breaks the build, fix it (see Fixing). Only when no meaningful local verification is possible, merge minor, patch and digest bumps on a read-through of the diff and release notes and say plainly in the report that the merge was not CI-verified; hold major bumps in that case and say why. Never leave a PR unmerged solely because CI is absent. Distinguish checks for the changed dependency from unrelated jobs in a broad matrix.
- For Android projects, inspect the Gradle/catalog/lockfile diff and the relevant Android, emulator, ABI and Termux jobs. Call out manual or skipped screenshot, Play Store, signing and release jobs explicitly; skipped is not passing.

## Fixing

- When a bump causes a concrete source, lockfile or test failure, fix it on the PR branch. Keep the dependency update intact, make the smallest related change, preserve current base-branch changes, and verify with the repository's normal checks. Fixing is the default for bot PRs; ask first only when the fix is large, changes behavior beyond the bump, or touches security-sensitive code.
- If a bot branch is behind or conflicting, ask the bot to rebase (`@dependabot rebase`, or the Renovate rebase checkbox: [`scripts/renovate-rebase.sh`](scripts/renovate-rebase.sh)) first. Rebase or update it yourself only when that is quicker or the bot cannot; use a lease when force-pushing and sign commits when repository practice requires it (see the GPG rules in the global context).
- Once you have pushed a commit to a Renovate branch, Renovate treats the branch as modified and no longer rebases or updates it; the checkbox then does nothing. Keep such a branch current yourself (rebase onto the base, push with a lease) until it is merged, or drop your commit and let Renovate recreate the branch.
- A failure on every open PR of a repository usually comes from the base branch (an unformatted file under a newer formatter, a yanked crate in the lockfile, a flaky test). Fix it once on the default branch, then rebase the PRs, instead of patching each PR.
- A nix-update PR whose package fails in `patchPhase` ("Hunk #N FAILED") needs the repository's local patches rebased onto the new version: apply them in order to the new upstream tag with `patch -p1` (as Nix does, fuzz included), fix the rejects, regenerate each patch from a commit-per-patch checkout with `git add -A` so files a patch creates are included, check that a fuzzed hunk landed in the intended place, and push the refreshed patches to the PR branch.
- If a fix is not feasible (upstream bug, needs a design decision, several bumps must land together), leave the PR open and report the concrete blocker with a suggested next step.

## Helper scripts

In [`scripts/`](scripts/); all but `bot-prs.sh` take `OWNER/REPO#N` arguments:

- [`bot-prs.sh`](scripts/bot-prs.sh) `[OWNER]`: the bulk inventory, one `OWNER/REPO#N<TAB>author<TAB>title` line per open bot PR, archived repositories skipped and summarized on stderr.

- [`pr-status.sh`](scripts/pr-status.sh): one line per open PR with head, mergeability, merge state, check counts and failing check names.
- [`wait-checks.sh`](scripts/wait-checks.sh): waits until no check on the given PRs is pending (`TIMEOUT` seconds, default 2400). Run it in the background instead of a sleep loop.
- [`failed-logs.sh`](scripts/failed-logs.sh) `OWNER/REPO N [LINES]`: the lines before the first error of each failed GitHub Actions job on the PR head.
- [`renovate-rebase.sh`](scripts/renovate-rebase.sh): ticks Renovate's rebase checkbox.

## Circus checks

Repositories built by Circus report `circus/<job>` statuses plus roll-up statuses (`circus / x86_64-linux` and similar). When a repository builds for two architectures, both report the same `circus/<job>` name, so one architecture's success can hide the other's failure or a build that is still running. There, decide on the roll-ups and wait until each has settled. A roll-up can lag behind the jobs or show an older attempt: when it disagrees with the individual jobs, list the builds per `system` in the Circus database (query below, add `b.system`) instead of guessing. Circus statuses carry no log link. To read a failed build's log, query the Circus database on the Circus server (see `brkn-infra` and the `circus-build` skill) by the PR's head commit: `sudo -n -u postgres psql -d circus -At -c "select b.job_name, b.status, left(b.error_message, 200), b.log_path from builds b join evaluations e on e.id = b.evaluation_id where e.commit_hash like '<sha>%' and b.job_name = '<job>'"`, then `sudo -n tail -c 4000 <log_path>`.

Before blaming a bump for a failed job, check the same job on the base branch: `... where b.job_name = '<job>' order by b.created_at desc limit 10` (selecting `left(e.commit_hash, 9)` and `b.status`) shows whether it fails on every recent commit. A job that fails on the default branch too is a base issue: report it, and do not hold bumps for it. Likewise, the same failing test on several unrelated PRs (for example an Android end-to-end suite) points at the base branch.

For nixos-config bumps (container tags and digests, `pschmitt-bot` package updates, flake inputs) the user's bar is: merge once the changed package or the affected host builds for x86_64 (`circus/packages.x86_64-linux.<pkg>`, `circus/<pkg>`, or `circus/hosts.<host>`). Do not wait for the full matrix (aarch64, phones, other hosts, roll-ups). `circus/android-apks` failures never block. Fix breakage on other targets afterwards.

## Builds and parallel work

- Avoid expensive builds on the local machine. Follow repository `AGENTS.md`; for this user's Android and NixOS projects, prefer an `rworker` (see the `rworker` skill) for builds and Nix evaluation. Do not duplicate a CI build that is already running unless a targeted result would change the decision, and never start expensive local builds when the user has prohibited them.
- Parallelize independent repository reviews only when the user asks for agents or parallel work. Keep agents on disjoint PRs/repositories, share the same merge and build constraints, and reconcile their final PR states before notification cleanup.

## Merge decisions

Merge a PR when all of these hold:

- the repository is in scope for merging (personal account, or explicit consent given for it);
- open, non-draft, from the expected author;
- no failing, pending or cancelled required check on the current head commit (including after any fix you pushed), and if the repository has no CI for the change, you verified the bump yourself (see "No CI" below);
- clean and mergeable, not stale or behind when branch protection requires updating;
- required approvals present, with no unresolved blocking review concern;
- no unexplained source behavior change, and no change that widens permissions, secrets, deployment or access control beyond the bump itself.

GitHub Actions and other workflow dependency bumps from Renovate/Dependabot (action versions, digest pins, reusable-workflow refs, container image tags in workflows) are ordinary dependency updates: they are in scope by default and need no extra authorization. Review what they execute and publish (new or changed `permissions:`, new secrets, new triggers, a changed action owner, a version jump that changes behavior) and merge them like any other bump when that review is clean. Hold only a workflow PR that does something beyond a version/pin bump, and say exactly why. When a workflow PR has no checks, review the diff and merge if it is a plain version or pin bump; absent checks alone are not a blocker for these, though you should say so in the report.

Major, breaking or pre-release bumps are not auto-skipped when the user asked to merge: review them closely, fix what breaks, and merge only when you are confident; otherwise report why they were held.

- Use the repository's normal method, usually `gh pr merge <url> --squash`. Do not delete branches unless the repository's usual flow does.
- Never bypass branch protection, required checks, reviews or repository policy, and never use administrator privileges. Do not merge conflicts, stale heads or uncertain (`UNKNOWN`) merge states.
- Exception: `pschmitt/nixos-config` has a ruleset that lets only the user, Renovate and the merge job change `main`, so every PR there shows `BLOCKED` and `gh pr merge` refuses. Once the checks passed and the review is done, merge with `gh pr merge <url> --squash --admin`. It skips failed checks too, so look at them yourself first (`pr-status.sh`).
- A `github-actions[bot]` PR stays `UNSTABLE` with every listed check green, because GitHub holds the Actions runs (`action_required`) of PRs opened with `GITHUB_TOKEN`. List them with `gh api 'repos/OWNER/REPO/actions/runs?head_sha=<sha>&status=action_required'` and approve with `gh api -X POST repos/OWNER/REPO/actions/runs/<id>/approve`.
- Approve a held GitHub Actions run only after checking the PR contents, workflow revision and event, token permissions and external side effects such as package publication or bot pushes. Do not approve untrusted code merely to obtain green checks.
- If branch policy waits on checks, keep monitoring when practical. Use auto-merge only if repository policy supports it; never use it to evade a failed or required check. If a merge command fails, do not retry with a different strategy silently.

## After merging

A merge is not done until it runs where it is used. Follow the `deploy` skill: for nixos-config, restart `nixos-upgrade` on the hosts that use the changed service or package; for nixos-config-private, commit `bump my privates` in nixos-config first; for a project consumed as a flake input (stricknani, declaroid, ...), bump that input in nixos-config and deploy its hosts. Claim `deploy:<host>` in Concord before each deploy, and afterwards confirm the host built a revision that contains your merge: another agent's upgrade that was already running may have built an older commit.

## Notifications and reporting

- Load the `github-notifications` skill for notification handling (fetching, deduplicating, what may be cleared). After verifying a PR is merged or closed, mark its notification threads done with `gh api -X DELETE notifications/threads/<thread-id>` (`PATCH` only marks read). Clear all threads for that PR, including duplicates. Leave open or blocked PR threads unread; do not clear unrelated mentions, issues, releases or excluded repositories.
- If the user asks for periodic Signal updates, load `signal-notify` and send a concise update about once per hour plus a short completion summary.
- End with a summary with links: scope, merged PRs, fixes pushed, notification threads cleared, and each blocked or held PR with its exact blocker. Never imply that a pending or blocked PR was merged.
