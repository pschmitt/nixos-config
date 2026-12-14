---
name: ha-custom-integration
description: Use when creating, publishing, updating or documenting a Home Assistant custom integration repository, including HACS/Marketplace setup, branding, README badges, catalog submission, release checks, its Nix flake and Circus project, and updating its submodule in the HA configuration after a push.
---

# Home Assistant custom integration

Use this checklist for an integration's **public GitHub repository**. For a
configuration-repo submodule or live HA deployment, also load `ha` and follow
that repository's `AGENTS.md`; for the public README, load `readme`. Never put
instance URLs, tokens, real account data or private infrastructure in the
integration repository or its screenshots.

## Choose the repository

1. Choose a stable, unique integration `domain`. When the integration lives in
   an existing project, keep it in that repository and use its GitHub owner and
   name for all links. For a standalone integration, create a public repository
   with a description, relevant topics and issues enabled. Keep the source at
   `custom_components/<domain>/`; the directory and manifest domain must agree.
2. Include a valid `manifest.json` with `domain`, `name`, `version`,
   `documentation`, `issue_tracker` and `codeowners`; include a root `hacs.json`
   with `name`. Point documentation and issue links at the repository that will
   actually be published, especially after forking.
3. Add branding before release: put at least
   `custom_components/<domain>/brand/icon.png` in the repository, or provide
   domain-specific assets in the Home Assistant brands repository. Check image
   legibility in light and dark themes and licensing of third-party marks.
4. Write a short root `README.md` with a concrete description, features,
   installation, first-run configuration and a license link if licensed.
   Follow `readme`; put long options, examples and troubleshooting in `docs/`.
   Verify every relative link. Add a `LICENSE` when distributing under a
   license; do not invent one when adapting upstream code.
5. If this repository is used as a submodule, add it to the HA configuration
   repository and follow its symlink/deploy conventions. Edit the authored
   source, not a symlinked installation. Do not treat a submodule checkout as
   the canonical GitHub release.
6. Package it for Nix and build it in Circus (next section).

## Nix flake and Circus

Every integration ships a flake, so NixOS users can install it and Circus
builds it. Copy the template in [references/nix-flake.md](references/nix-flake.md):

- `nix/package.nix` builds the component with nixpkgs'
  `buildHomeAssistantComponent`; map each manifest requirement to
  `home-assistant.python3Packages.<name>`, or the build's manifest check fails.
- `flake.nix` exposes `packages.<system>.{<domain>,default}` and an
  `overlays.default` that adds `pkgs.home-assistant-custom-components.<domain>`.
  In a project with its own flake (a daemon or CLI), add those two to the
  existing outputs instead and keep the project's `default`.
- Add `.github/logo.png` (or `.svg`), a relative symlink to the brand icon: the
  circus-extras dashboard looks there. Draw a simple original SVG when the
  repository has no icon, and use it for the brand icon too.
- Add a "Nix" section to the README and `/result` to `.gitignore`.
- Lock and build on an `rworker`, never locally: `nix flake lock`, then
  `nix build .#default` and the overlay
  (`pkgs.home-assistant-custom-components.<domain>`).
- Add the repository to nixos-config `services/circus/projects.nix`
  (`<repo>.jobsets.x86_64 = packages;`, `repository = ...` when the GitHub name
  differs, `job "<branch>" ...` when the default branch is not `main`). First
  check that nixos-config-private's `services/circus-private-projects.nix`
  does not declare it too: a second definition breaks rofl-15's evaluation.
  Then deploy rofl-15 (`deploy` skill).
- Build the branch the HA configuration actually tracks: a fork can have a
  stale default branch (homeassistant-bunq: `master` on GitHub, work on `main`).

## Install badge and catalog

For an integration, add this direct-install badge to the README, substituting
the **origin** GitHub owner and repository (not an upstream fork):

```markdown
[![Open this integration in Home Assistant Marketplace](https://my.home-assistant.io/badges/marketplace_repository.svg)](https://my.home-assistant.io/redirect/marketplace_repository/?owner=OWNER&repository=REPOSITORY&category=integration)
```

The Marketplace link requires Home Assistant 2026.11 or later. It can register
an unlisted repository as a custom repository; do not describe the badge as
proof of public catalog inclusion. For older installations, document the HACS
custom-repository flow if needed. Replace obsolete `hacs_repository` badges
when refreshing installation docs.

For **public catalog listing** (not needed for direct custom installation):
run both [hassfest](https://github.com/home-assistant/actions) and the
[HACS action](https://github.com/hacs/action) without exclusions; publish a
GitHub **release**, not just a tag; verify repository metadata, manifest,
`hacs.json`, and branding. Then follow the
[Marketplace catalog guide](https://contributors.home-assistant.io/marketplace/guides/catalog/)
for the owner/contributor submission to `hacs/default`. Do not claim listing
before acceptance.

## Entity icons and CI

- Give entities meaningful Material Design Icons in the integration's
  `icons.json`. Match each platform and key to the entity's translation key.
  Add state icons where they help distinguish states, and verify HA serves
  the icons after installing the integration.
- Run Hassfest and Ruff through
  `pschmitt/ci-workflows/.github/workflows/home-assistant.yaml@main`. Keep push,
  pull request, schedule and manual triggers in the caller. Scope `lint-path`
  to the integration when the repository contains other Python code. Preserve
  repository-specific tests and publishing workflows.

## Before announcing a change

- For a new integration, verify the icon exists, the repository README links to
  the setup guide and shows the install badge, and the guide covers the required
  server configuration. Run these checks for integrations in existing projects
  too.
- Validate credentials during the config flow. On startup, start the network
  connection in a background task and let entities handle the initial
  unavailable state. Check that Home Assistant reaches `RUNNING` after a restart.

- Validate the integration on the supported HA version and run its existing
  tests and formatting/lint checks. Bound network I/O and avoid blocking HA
  startup with first polls or long-lived tasks; follow the hosting config's
  startup guidance.
- Test installation from the actual release or repository, config flow and
  restart. Check that README instructions and badge resolve to the intended
  repository. Review `git diff` and keep unrelated submodule changes out of
  the release.
- If this integration needs a HA instance restart, coordinate it separately
  from the repository documentation change.

## After every push: update the HA submodule

Whenever you push to an integration that the HA configuration repository
carries as a submodule, update that submodule in the HA repository and commit
the bump in the same task, without asking. Follow its `docs/integrations.md`
("Updating submodules"): fast-forward only, skip submodules with another
agent's uncommitted work, and run git on the HA host rather than over SSHFS
when the update adds symlinks.
