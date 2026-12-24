# CI

## Builds

Circus evaluates [`circusJobs`](../flake.nix) for x86_64 and aarch64,
including host systems, images, packages and flake checks. Six jobsets split it
up: `homelab` (home servers, Pis, checks, x86_64 packages), `workstations`
(ge2, gk4, x13), `cloud` (rofl-*, oci-*), `assets` (installer ISOs, the
rworker OpenStack images, the sensor VM), `android` (the phones' TermuxPP
systems and Termux packages) and `aarch64-pkgs` (the other aarch64
packages). It dispatches native
ARM jobs to ephemeral GitHub Actions builders and reports results to GitHub.
The publishing runner publishes built ISO and worker images from the cache.

Circus effects publish phone system closures and update their upgrade pins.
See [the binary cache documentation](../services/harmonia/README.md) for how
hosts download build results.

The LAN cache mirror looks up successful Circus host outputs for the current
`main` commit and pulls their signed closures. It keeps the existing local
roots until replacement builds are available. See the [Circus service
configuration](../services/circus/README.md) for details.

## Workflows

| Workflow | Trigger | Purpose |
| --- | --- | --- |
| [`lint`](../.github/workflows/lint.yaml) | Push, pull request | Lint the repository |
| [`flake-lock`](../.github/workflows/flake-lock.yaml) | Daily | Update `flake.lock` |
| [`nix-update`](../.github/workflows/nix-update.yaml) | Daily | Open a pull request with package updates |
| [`nix-update-merge`](../.github/workflows/nix-update-merge.yaml) | Circus and Lint results, hourly | Merge package updates that passed their checks |
| [`nix-update-rebase`](../.github/workflows/nix-update-rebase.yaml) | Manual | Rebase open package update pull requests |
| [`nix-rpi-images`](../.github/workflows/nix-rpi-images.yaml) | Manual | Build Raspberry Pi images |
| [`nix-systempackages-diff`](../.github/workflows/nix-systempackages-diff.yaml) | Pull request | Compare `systemPackages` between revisions |

## Dependency updates

Renovate opens pull requests for pinned container images and other dependencies,
as configured in [`renovate.json`](../renovate.json).
Who may change `main` is described in [`.github/CI.md`](../.github/CI.md#who-can-change-main).

Third-party GitHub Actions are pinned to commit SHAs, with the version in a
comment. Dependabot updates both ([`dependabot.yaml`](../.github/dependabot.yaml)).
