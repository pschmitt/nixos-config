# Repository Guidelines

## Environment preparation
- Before invoking the `nix` CLI inside this repository, run `source /etc/profile.d/nix.sh` **only when working in the cloud environment**. Do not source it when running from the Codex CLI or GitHub Copilot context.
- After sourcing (cloud only), verify the installation with `nix --version` if needed.
- When suggesting commands that use a flake selector, always single-quote the selector. Example: use `'.#<host>'`, not `.#<host>`.
- To decrypt SOPS files in this repo from Codex/CLI contexts that do not have `~/.config/sops/age/keys.txt`, export an age key derived from the main SSH key first:
  `export SOPS_AGE_KEY="$(ssh-to-age --private-key -i ~/.ssh/id_ed25519)"`
- Prefer updating SOPS values with `sops set`. Example:
  `sops set ~/git/svc/sops/example.yaml '["app2"]["key"]' '"app2keystringvalue"'`
- After any SOPS change, always verify it by comparing the previous and the new version by key name and short value hash (`sops decrypt --extract '["a"]["b"]' FILE | sha256sum | cut -c1-8`). Never print or diff the decrypted plaintext: that leaks the values into the transcript.
- Default to SOPS for anything that even remotely smells like a secret or an identifier — not just passwords/tokens/keys, but also things like TLS/SSH fingerprints, device serials, account IDs, or other values that authorize access or identify a specific person/device. When in doubt, treat it as SOPS-worthy rather than committing it in cleartext to a tracked Nix file (it would otherwise land in the world-readable Nix store). Inject such values at activation/runtime (e.g. `sops.templates` referencing `config.sops.placeholder.*`, or `config.sops.secrets.*.path`) rather than baking them into generated config via `pkgs.formats.*` at eval time.

## Evaluation and builds
- Keep large scratch trees and archives in a project-specific directory under
  `~/build` or on the remote worker, not `/tmp` (which may be memory-backed).
  Remove your own temporary artifacts when finished.
- Protect interactive machines and shared services from heavy workloads. Lightweight
  operations such as `nix flake update`, `nix flake lock`, metadata inspection,
  and small targeted evaluations may run locally. Consider fetch size, CPU,
  memory, and current host load; stop and move the work if it becomes costly.
  Plain binaries already on PATH (`statix`, `nixfmt`, `git`, `sops`) are fine.
- Run builds, `nix flake check`, full system or multi-host evaluations, and
  other substantial or uncertain workloads on an ad-hoc `rworker` (see the
  `rworker` skill); use a
  shared remote build host (see the private `brkn-infra` skill) only for quick
  one-offs. Either way: rsync the working tree(s) to
  `~/build/<project>` (`rworker sync` or the `nix` skill's
  `scripts/remote-sync.sh` do this; by hand, exclude `.git/` and
  `.terraform/`: the private `tofu/` holds gigabytes of providers. Remove any
  stale `.git` there so the path flake sees untracked files), then run `nix` over SSH with
  `--override-input nixos-config-private path:<remote private checkout>`
  for uncommitted private changes. If a lock-file update runs remotely, copy
  `flake.lock` back afterwards and check for concurrent changes first.
- On a shared build host, keep remote build directories from accumulating. Before starting a new run,
  remove only stale build files or directories that you can identify as left
  by your own earlier runs; never delete another agent's files or anything
  whose ownership is unclear. Prefer an agent- or run-specific directory when
  multiple agents use the same remote, and avoid syncing with deletion into a
  shared directory. Periodically check `~/build` usage and clean up your own
  obsolete work directories when no job is using them.
- Background jobs on the remote: start them detached (`nohup ... &`) and poll
  with a pattern that cannot match the polling command itself.

## Deployment
- Verify changes before committing when practical. For small, low-risk fixes, deployment is the verification as described below.
- **Quick and simple fixes go straight to the target.** For a small, low-risk
  change (a service option, a package bump, a one-line fix), do not first
  evaluate or build it on an `rworker` or a shared build host: commit, push
  and deploy to the affected hosts by restarting `nixos-upgrade.service` after
  pushing, and let the deploy be the check. The
  user's time and internet bandwidth count; a separate pre-verification round
  trip is wasted effort here. This holds especially when the target is not far
  behind `main`, so the deploy builds little. Build on the target, not on the
  host the agent runs on (the heavy-workload restriction above stays).
  Use an `rworker` for large or risky changes (many hosts, refactors, flake
  input bumps, anything whose closure is big or whose failure would be hard
  to undo). When unsure which side of the line a change is on, ask, briefly.
- After pushing, load the `ci-watch` skill: start one background watch for the pushed commit and continue with independent work; never poll CI status yourself.
- After making changes, deploy to the target systems:
  - **Before committing** (e.g. to test uncommitted changes): run `just deploy TARGET_HOST` from a different host; it builds and switches on the target. Do not omit the target, since that builds locally. If the agent is running on the target, use a remote build and deploy the prebuilt closure instead.
  - **If already committed**: deploy by SSH'ing to the target host and restarting `nixos-upgrade.service` (`systemctl restart nixos-upgrade.service`).
- Deploy embedded Home Manager through its NixOS host configuration using the
  same committed or uncommitted workflow above.
- **Coordinate deployments through Concord.** Concord claims cover files and
  modules, so two agents deploying to the same host do not clash unless they
  claim the target explicitly:
  - Before `just deploy <host>` or restarting `nixos-upgrade.service` on a
    host, call `inspect_work`, then `start_work` with `modules:
    ["deploy:<host>"]` (use the workspace id below). If another agent holds
    that module, do not deploy: wait for its `finish_work`, or ask it with
    `update_work(operation="prompt", ...)`.
  - Release the claim with `finish_work` as soon as the switch is verified
    (`readlink -f /run/current-system`, units active), not at the end of the
    whole task.
  - Deploy from an explicit commit SHA, and check first for another agent's
    in-progress rebase or unpushed state in the shared worktree.
  - If `just deploy` reports an SSH timeout, keep the claim until you have
    verified whether the switch actually succeeded (see the gotchas below).
  - Shared service hosts (those running many unrelated services) are the
    likeliest collision points: never skip the claim there.
- **Deployment gotchas**:
  - `just deploy <host>` can report failure even when the switch actually succeeded if NetworkManager restarts during activation and terminates the SSH session (`Timeout, server <host> not responding`). The remote `nixos-rebuild switch` process continues running to completion. When this happens, re-`ssh` and verify `readlink -f /run/current-system`, check generations (`nix-env -p /nix/var/nix/profiles/system --list-generations | tail -3`), and confirm units are active.
  - Hosts with `services/initrd-luks-ssh-unlock.nix` present a distinct SSH host key while in initrd waiting for LUKS unlock (`/etc/ssh/initrd/ssh_host_{ed25519,rsa}_key`). A changed host key warning during the boot/unlock window is expected.
- **Verifying refactors are behavior-preserving**:
  - Compare secrets evaluation: `nix eval .#nixosConfigurations.<host>.config.sops.secrets --apply 's: builtins.mapAttrs (n: v: toString v.sopsFile) s' --json` and diff.
  - Compare full system: compare `config.system.build.toplevel.drvPath`. Use `nix-diff <before.drv> <after.drv>` to confirm differences are limited to flake input hashes (`etc`, `etc-profile`, `etc-nix-registry.json`) and not systemd units, packages, or services.
  - Take the baseline from a clean `git archive HEAD` export (public and private), evaluate every host (ISOs included), and also diff the rendered service configs a change touches: nginx config (build the `nginx.conf` derivation referenced by the nginx unit), `config.services.monit.config`, `config.security.acme.certs`, and `config.sops.secrets` (sopsFile per secret).
- **Ad-hoc backups on hosts**: before a risky live operation (service major upgrade, DB migration, manual data fix), store safety backups under `/mnt/data/backups/<service>/<date>-<what>` (e.g. `/mnt/data/backups/netbox/2026-10-02-pre-4.7-dump`), mode `700`, owned by root or the service user. Don't scatter them elsewhere (e.g. `/mnt/data/srv/<service>-backup`), and report the path so it can be cleaned up afterwards.

## Private configuration repository
- **Never put a secret in this repository, full stop.** Treat this public
  repository as safe to publish, and treat that as a hard constraint, not a
  goal to balance against convenience. All secrets and sensitive material
  must live in `pschmitt/nixos-config-private`, never in tracked files here.
  This includes private SOPS ciphertext, credentials, passwords, tokens, private
  keys, SSH/TLS fingerprints and host keys, device serials, account IDs,
  inventory/provider credentials, private infrastructure records, and
  secret-bearing helper or provisioning scripts. If you are unsure whether
  something belongs here, it doesn't — put it in the private repo instead.
- Keep only public interfaces, non-sensitive defaults, and references in this
  repository. Private modules, secrets, and infrastructure config live in the
  private repository instead; this repository contains only references to
  them through the private flake input. See that repository's own
  `AGENTS.md` for its internal layout (host/secrets structure, SOPS
  conventions, etc.) — don't duplicate that detail here.
- The flake references `nixos-config-private` as
  `github:pschmitt/nixos-config-private`, a normal flake input pinned in
  `flake.lock`; it follows the top-level `nixpkgs`. Fetching it requires a
  GitHub token. Every host gets one through `access-tokens` in `nix.conf`
  (system-level via `profiles/base/nix/secrets.nix`, user-level via
  `home-manager/devel/nix.nix`). Do not remove that plumbing or replace the
  GitHub input with `path:./private`.
- Edit the private repository through its separate local checkout when needed.
  Set `PRIVATE_CONFIG_DIR` for scripts here that need it. Commit and publish
  changes there first; then update this repository's lock file with
  `nix flake lock --update-input nixos-config-private`. Always use the commit
  message `bump my privates` for that lock-file commit.
- The canonical SOPS configuration is `nixos-config-private/.sops.yaml`.
  Scripts use it for private-repository secrets;
  do not recreate a public `.sops.yaml`.
- The default SOPS file is `secrets/nixos-shared.sops.yaml` in the private
  configuration checkout (set from the private flake input as `sops.defaultSopsFile`).
- For secrets in the host-specific file (`sops.hostSopsFile`), use the helper from
  `modules/sops.nix` rather than repeating `sopsFile`:
  ```nix
  sops.secrets."foo/bar" = config.sops.mkHostSecret { };
  sops.secrets."foo/baz" = config.sops.mkHostSecret { owner = "svc"; };
  ```
- Never add a secret or sensitive identifier here merely because it is
  encrypted, obfuscated, or needed by a script. If a public module needs one,
  expose a runtime or activation interface and source the value from the
  private input, SOPS, or a host/runtime secret path.
- The private flake gets the public modules it may use through the
  `publicModules` specialArg (this flake's `nixosModules`). Export a module
  there (or an option-based module under `modules/`) instead of letting the
  private repo import files or helper functions from this tree by path.
  Removing or renaming an export is a breaking change for the pinned private
  input: land the private side and `bump my privates` first.

## Concord workspace
- This repository is the designated primary Concord workspace for all public and private NixOS configuration work:
  - Workspace ID: `github.com/pschmitt/nixos-config`
  - Repo root: `/home/pschmitt/devel/private/pschmitt/nixos-config.git`
- When working on private configuration, secrets, or tofu changes from the private checkout, coordinate under this workspace id so tasks, active claims, and file overlap warnings remain visible across both checkouts.

## Repository layout
- `hosts/`: Per-host NixOS configurations (`hosts/<hostname>/default.nix`).
- `modules/`: Shared NixOS modules and custom option definitions.
- `modules/home-manager/`: Shared Home Manager modules.
- `home-manager/`: User-level Home Manager configurations.
- `profiles/base/`: Common machine baseline.
- `profiles/features/`: Optional capabilities (e.g. `network/`, `desktop/`, `work/`).
- `profiles/specializations/`: Machine classes and reusable host roles.
- `services/`: Service modules, including reusable Home Manager user services.
- `pkgs/`: Custom package definitions.
- `overlays/`: Nixpkgs overlays. Follow [overlay rules](overlays/AGENTS.md)
  for placement, composition and the mandatory hotfix review on Nixpkgs bumps
  and at least monthly.
- `profiles/hardware/`: Hardware-specific configuration snippets.
- `docs/`: Human documentation, linked from `README.md`.

## Code Style
- Nix code changes should be formatted correctly with `nixfmt`.
- `statix` checks should pass. After Nix code changes, run `statix check` (the binary on PATH, or `nix develop` on an `rworker`; see "Evaluation and builds").
- Also run `deadnix` on an `rworker` when it is not on PATH to catch unused arguments or bindings. Drop genuinely unused args; `_`-prefix intentionally-unused lambda args (`_name: fs: ...`). This includes overlay arguments (`final: _prev:`) and derivation arguments (`_finalAttrs:`) when they are unused; do not retain unused conventional arguments just to match an idiom.
- Tofu code changes should be formatted with `tofu fmt`.
- **Never** write code with trailing whitespace.
- Don't use `with lib;`. Qualify explicitly (`lib.mkOption`, `lib.types.str`, `lib.mkIf`) — that is the repo-wide style. For many uses in one scope, prefer `inherit (lib) mkOption mkIf types;` over `with`. This applies to package `meta` blocks too (`meta = { license = lib.licenses.mit; ... }`, and `maintainers = with lib.maintainers; [ pschmitt ];`).
- The git-hooks.nix pre-commit hook calls a `pre-commit` from the dev shell.
  If a commit fails because that binary is missing, run `just dev-hooks`: it
  evaluates the dev shell on a remote build host, reinstalls the hook and pins the shell
  with a GC root. Never bypass the hook with `--no-verify` instead.
- New files must be staged with `git add` (e.g. `git add -N <file>`) before they are visible to flake evaluation.
- Build structured configuration with `pkgs.formats.{yaml,toml,json,ini}` and an attrset, not hand-concatenated strings. Example: `(pkgs.formats.yaml { }).generate "x.yaml" { ... }`.
- Nothing is fetched at evaluation time: no `builtins.fetchurl`,
  `builtins.fetchTarball` or `builtins.fetchGit`. Use a flake input (with
  `flake = false` for non-flakes; `file+https://` for single files) or
  `pkgs.fetchurl`/`fetchFromGitHub` with a hash.
- Reference executables through their package (`lib.getExe pkg`,
  `${pkg}/bin/x`, a NetBird client's `wrapper`, `config.nix.package`), not
  `/run/current-system/sw/bin/...`. Keep `/run/current-system` only where a
  runtime path is the point: commands run on *another* host over SSH, PATHs
  of user sessions, sudo/polkit rules that must match the invoked path, or
  tools that must match the running compositor.
- New flake inputs follow ours where they take them: `nixpkgs`,
  `home-manager`, `flake-utils`, `flake-parts`, `systems`,
  `pre-commit-hooks`. Leave an input unfollowed only on purpose (binary cache
  hits or a pinned toolchain) and say why in a comment.
- `system.stateVersion` is set per host in `hosts/<host>/default.nix`. Never
  set it in a shared profile and never bump an existing host's value.

## Service conventions
- **nginx**: every certificate uses DNS-01; `modules/nginx-vhost.nix`
  defaults `acmeRoot` to null, so do not set it per vhost. Put a vhost behind
  the Kanidm SSO gate (oauth2-proxy) with `sso.enable = true` (plus
  `sso.kanidmGroup`, `sso.haIngressBypass`, `forceHeaderBypass` or
  `apiKeyBypass` as needed); every location then gets the auth_request
  directives, and a location that must stay public sets `sso = false`
  (redirect-only locations, feeds,
  endpoints with their own auth). Set `services.nginx.rejectUnknownHosts` on
  every host that is public or that a public host proxies to: `allow`/`deny`
  on mesh addresses does not stop requests that arrive through such a proxy.
- **Monit**: declare checks with `services.monit.checks.<name>`
  (`modules/monit-checks.nix`): typed target/group/dependsOn/restartUnit/
  every, rule statements in `conditions`. Do not append raw text to
  `services.monit.config`. Check names are attribute names, so a host-local
  check must not reuse a shared check's name.
- **ktunnel**: use `services.ktunnel.tunnels.<unit>` (`modules/ktunnel.nix`).
- **Containers** (`virtualisation.oci-containers`):
  - Prefer the native NixOS module when one exists. Moving a stateful
    service (databases, app data) from a container to a native module needs
    a backup under `/mnt/data/backups/<service>/` and the user's go-ahead.
  - Pin a release tag with a Renovate annotation, never a bare `latest`:
    ```nix
    # renovate: datasource=docker depName=ghcr.io/org/app
    appVersion = "v1.2.3";
    # ...
    image = "ghcr.io/org/app:${appVersion}";
    ```
    Add `versioning=semver-coerced` when upstream mixes `1.2.3` and `v1.2.3`
    tags. Renovate opens the bump PRs.
  - Only images without usable release tags (nightly/develop channels, own
    images without releases) use `image = "repo:tag@sha256:<digest>";`; the
    digest rule in `renovate.json` keeps those current.
  - When pinning an image that currently floats, pin what the host is
    running (`docker|podman image inspect`, then find the tag with the same
    digest, e.g. with `crane digest`) so the pin itself does not change the
    deployed version.
- Shell scripts in Nix:
  - Follow the `shell` skill for script bodies.
  - Non-trivial scripts (branching/loops): put the body in a sibling `scripts/<name>.sh` and wrap it with `pkgs.writeShellApplication` with appropriate `runtimeInputs`. The wrapper provides `set -euo pipefail` and build-time shellcheck.
  - Avoid `writeShellScriptBin` for non-trivial scripts.
  - In Home Manager, wrap repo scripts into the profile with shared helpers in `modules/home-manager/script-lib.nix` (`wrapScript` / `wrapDir` / `toFiles`).

## Option naming
- Put options in the namespace that owns their behavior: use native namespaces
  such as `services.*`, `programs.*`, `hardware.*`, `domains.*`, and `system.*`.
- Do not introduce a `custom.*` namespace. Keep repo-owned `dotfiles.*` options
  lean and mean, reserving them for cross-layer or user-facing configuration
  that has no more specific native namespace.
- For features shared between NixOS and Home Manager, declare reusable options
  in shared modules imported by both contexts and bridge system values explicitly
  in `home-manager/default.nix`.
- For machine capabilities, use canonical facts under `hardware.*` and bridge
  them into Home Manager rather than introducing ad hoc host flags.
- Before adding a host fact under `home-manager/host.nix`, check whether it
  should instead be a NixOS-side option in `modules/`.

## Host composition
- Follow the ownership boundaries in [Architecture](docs/architecture.md).
  Reusable option-driven implementation belongs in `modules/`; profiles
  select capabilities and defaults; hosts select roles and supply local values.
- Keep dependency imports with the capability that needs them, rather than
  relying on a parent or sibling to import prerequisites. Repeated imports
  are not by themselves proof of duplicated runtime configuration.
- Keep `profiles/base/` intentionally universal. Put optional applications
  and runtimes in `profiles/features/`, selected by roles. Preserve existing
  consumers when moving files; separate moves from behavior changes.
- Prefer options beside their guarded implementation. Split declarations
  when multiple module systems need them. Avoid wrappers that merely rename
  one import without adding policy or a useful composition boundary.
- `profiles/base/` is the common baseline. Optional capabilities live under
  `profiles/features/` (for example `network/`, `desktop/`, and `work/`), while
  machine classes and reusable host roles live under
  `profiles/specializations/` (for example `server/`, `laptop/`,
  `workstation/`, and `homelab-server/`).
- Keep every NixOS host's `hosts/<host>/default.nix` as its concise composition
  entrypoint. Avoid special-case entrypoint names such as `nixos.nix`; point the
  flake at the host directory or its `default.nix`.
- In a host `default.nix`, list shared profiles/features/roles first, then a
  blank line, then host-local modules. Sort imports alphabetically within each
  group. Keep this grouping consistent when adding imports.
- Keep Nix files focused on one capability or responsibility. Split host
  configuration into small, cohesive modules when that makes ownership clearer;
  do not scatter settings into arbitrary files or create modules that only add
  indirection. Keep each host `default.nix` import-focused and put related imports
  inside the module that owns that capability where practical (for example, an
  initrd Wi-Fi module should import its initrd SSH-unlock service).
- When reorganizing host modules, preserve the evaluated configuration: do not
  accidentally enable, disable, omit, or unprovision services. Verify that
  extracted settings and imports remain reachable from the host entrypoint. Keep
  module contents and service configuration unchanged when reorganizing imports;
  never omit an existing service just to shorten an import list.
- Don't create a specialization for a single-host stack unless it is a
  deliberate reusable concept; shared service groupings are appropriate when
  used by **2+ hosts**.
- Avoid host-specific conditionals in shared modules, profiles, or services.
  Do not branch on `config.networking.hostName`, expressions like
  `config.networking.hostName == "..."`, Home Manager `hostname`, or similar
  host facts inside shared module code when the behavior is only for one host.
- If shared code needs host-varying behavior, prefer adding a dedicated module
  option and setting it from the relevant host config instead of inspecting the
  host identity inside the shared module.
- Put host-specific overrides in a host-local module imported by
  `hosts/<host>/default.nix`.
  Shared modules should expose reusable options/defaults, not embed per-host
  exceptions.

## Home Manager
- There is one shared home config tree, used as a NixOS submodule. It is `osConfig`-free:
  modules read host facts from `config.host.*`, `config.mainUser`,
  `config.domains`, or the `hostname` specialArg — never `osConfig`.
- Host facts (`config.host.*`, declared in `home-manager/host.nix`) are fed by
  the bridge in `home-manager/default.nix` (integrated, from the NixOS `config`).
  Add new facts there rather than reaching into system state.
- A fact that gates an `import` (not just config) must be a `specialArg` (e.g.
  `guiEnable`, `bluetoothEnable`) — referencing `config` in `imports` causes an
  infinite recursion. See `home-manager/README.md`.

## Android devices (declaroid)
- Device configs are `android/<device>.nix`, pinned in `android/<device>.lock.json`.
- After every `declaroid lock` (or a hand edit of a lock file), run
  `declaroid fetch --push android/<device>.lock.json` before or with the commit.
  `declaroid apply` and CI build one APK bundle from **all** lock files, so a
  single APK missing from the binary cache breaks it for every device, and Play
  often stops serving old versions.

## NetBox
- When working on NetBox inventory or metadata tasks, load the `netbox` skill and follow its [conventions](./home-manager/devel/skills/netbox/references/conventions.md).

## Home Assistant
- For authenticated Home Assistant CLI access from this repo, prefer `zsh -lc 'zhj hass-cli ...'`.
- `zhj hass-cli` is the reliable path for service calls in this environment. Example:
  `zsh -lc 'zhj hass-cli service call light.turn_on --arguments entity_id=light.zha_hue_bedroom_light,brightness_pct=80,color_temp_kelvin=2518'`
- After editing Home Assistant YAML directly, reload the affected domain via `zhj hass::reload ...`.
- For automations, use `zsh -lc 'zhj hass::reload automation'`.
- Apply the same pattern to other HA domains after direct edits, for example scripts via `zsh -lc 'zhj hass::reload script'`.
