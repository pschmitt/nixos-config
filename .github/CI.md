# CI policy

Nix builds run in Circus, not in GitHub Actions: see [CI](../docs/ci.md) for
the jobsets and how results reach the hosts. Circus reports one check run per
jobset (`circus / homelab`, `circus / aarch64-pkgs`, ...) once all of its
builds are done, and a commit status per job it built
(`circus/packages.x86_64-linux.<name>`, `circus/hosts.<host>`). Jobs whose
outputs were already built get no status.

The `Lint` workflow runs four parallel jobs over every tracked file of their
kind: Actionlint; statix, deadnix and nixfmt; ShellCheck and Ruff; and the CI
regression tests. New files are covered without editing a list: opt out with
the linter's own directives (`# shellcheck disable=...`, `# noqa`). Linters come
from the locked nixpkgs, settings from `.shellcheckrc` and `ruff.toml`. The Nix
job is the shared `pschmitt/ci-workflows` `nix-lint.yaml`;
`.github/workflows/scripts/lint.sh scripts` runs the ShellCheck and Ruff checks
locally. Ruff's import order and formatting only apply to `.github/`: Nix
writers (`writePython3`) flake8-check packaged scripts at build time with
conflicting rules (79 columns, E203, W503).

ISO and Raspberry Pi images build weekly and on manual dispatch. Package
updates run daily, with four concurrent update jobs per category. Eligible
updates receive the `nix-update-patch` label. The merge workflow runs when a
Circus check run or `Lint` completes on a PR, and hourly. It only executes
default-branch code, rechecks the version change and update policy at the
current head, and squash-merges once Lint, the systemPackages diff and the
`circus / homelab` and `circus / aarch64-pkgs` check runs passed, with no
failed or unfinished Circus result on the commit. Updater workflows have
bounded timeouts and serialize overlapping scheduled/manual runs without
interrupting active updates.

Our own flake inputs (`github:pschmitt/*` except `nixos-config-private`) are
updated every six hours in their own PR (`chore/update-own-inputs`). The same
merge workflow merges it under the same checks, but only if its single changed
file is `flake.lock` and, compared with current `main`, the only change is
own inputs moving forward from the same repository. Everything else, including
any follows, must be identical. Third-party inputs stay in the daily
"Update flake.lock" PR, which is merged by hand.

## PR impact comments

The impact job compares the PR branch point and head commits, so changes that
landed on main after the branch forked are not incorrectly attributed to the PR. Each selected
configuration is evaluated once per revision for its kernel, system/Home Manager
package names and versions, and OCI image references defined entirely in public modules. Two workers bound memory
and CPU use. Successful JSON snapshots are cached by commit, target and snapshot
schema, so synchronizing a PR can reuse its base evaluation.

Identical changes are grouped in one editable bot comment. Unchanged targets
are collapsed; evaluation failures are explicit and fail the job. The artifact
contains full Markdown and JSON reports. ISO configurations are excluded from
broad changes, but included when their host directory is edited or explicitly
selected. Stale standalone Home Manager profiles are not evaluated.

The manual trigger accepts an open PR number. Reporter code comes from the
default branch, and obsolete runs cannot replace a newer head's comment.
The report describes metadata changes, not full system closures or runtime
service settings; unchanged versions do not prove unchanged package contents.

Package update PRs store their generated body in a file. Upstream release notes
are collapsed, line endings normalized, relative links point to the tagged
upstream repository, and long notes link to the complete release. A release
that only links to a Markdown changelog also includes the public file from its
release tag, while retaining the original link. Code fences
are preserved and closed before ending the collapsible section.

## Runner budget

Most checked-in workflow jobs share two repository-wide concurrency groups:

- `nixos-config-runner-nix`: one Nix image, flake-lock or system diff job.
- `nixos-config-runner-light`: one merge job.

Each group allows one occupied runner across all PRs. The `Lint` jobs are
outside the budget.
`queue: max` lets jobs wait without consuming runners or replacing other PRs'
pending jobs (up to GitHub's 100-job queue limit per group). Workflow-level
concurrency still cancels obsolete runs for the same PR/ref. Matrix limits alone
only apply inside one matrix and cannot enforce this repository-wide budget.

GitHub-managed default CodeQL setup and other automatically generated workflows
are outside this budget. CodeQL needs an explicit advanced-setup workflow using
these groups to join the limit. Already-running revisions keep their old policy;
existing PR branches acquire the budget when updated from main.
