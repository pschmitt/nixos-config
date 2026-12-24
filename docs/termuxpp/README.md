# TermuxPP phones

The Android phones of this configuration run the isolated TermuxPP nixpp
runtime: a declarative Nix guest (`aarch64-linux`, glibc) with Home Manager,
managed by `nixpp`. They are **not** NixOS systems or nix-on-droid
configurations.

Everything generic lives in the termuxpp repository: the guest system
modules, the Home Manager modules, the `nixpp` controller and how they work.
Start at its [documentation index](https://github.com/pschmitt/termuxpp/blob/main/docs/en/index.md)
and the [Nix guest system](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-system.md)
page:

- [nixpp command](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nixpp-cli.md):
  status, upgrade, rebuild, `--backup`, generations, `upgrade.json`
- [Activation and recovery](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-activation.md)
- [Services and `svc`](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-services.md)
- [Secrets (sops-nix)](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-secrets.md)
- [Building guest systems](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-builds.md),
  including remote builders and `rworker-nix`
- [Android integration](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-android-integration.md)
  (`rish`, permissions, `notify-send`, Tasker)
- [Native prefix and launcher](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-native-prefix.md)
- [Runtime compatibility](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-runtime-compat.md)
- [Architecture](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-architecture.md)

This directory only documents what is specific to these hosts. Building and
deploying them: [system.md](system.md).

## Hosts

| Host | Notes |
| --- | --- |
| `zf10` | No system overrides. |
| `p11` | Own launcher stub address; sshd and the ADB shell only on the home Wi-Fi networks (names in SOPS). |
| `mp4` | Slow storage: the thorough runtime check takes minutes. Hosts a Home Assistant helper (`su`-based). |
| `px5` | No system overrides. |

The hosts are listed in `termuxppHostConfigs` in `flake.nix`.

## How a host is wired

The phones use the same Home Manager entry point as the NixOS hosts,
`home-manager/home.nix`: its shared layer (`common.nix`) plus the phone layer
`home-manager/termuxpp`.

| Path | Role |
| --- | --- |
| `flake.nix` (`termuxppHostConfigs`, `termuxppConfigurations`, `packages.aarch64-linux.termuxpp-system-<host>`) | The host table and the outputs. |
| `profiles/termuxpp/mk-system.nix` | Builds a host with termuxpp's `lib.nixppSystem`: our user, `pkgs` with termuxpp's overlay, the optional `sshd` and `adb-reverse-tunnel` modules, the host's SOPS file and `nixpp.upgrade` (flake, lease). |
| `profiles/termuxpp/home-manager.nix` | The Home Manager side of every phone. |
| `hosts/<host>/system.nix` | The host's guest-system options (`system.*`, `services.*`, `sops.*`). |
| `hosts/<host>/home.nix`, `prompt.nix` | The host's Home Manager settings, identity and prompt color. |
| `home-manager/termuxpp/` | The phone layer of Home Manager (shell, tmux, gestures, `bin/`). |
| `modules/home-manager/termuxpp/` | Personal phone modules, below. |
| `profiles/termuxpp/setup-values.nix` | The private values of `nixpp setup`, rendered into the bootstrap's `setup.conf` (package `termuxpp-setup-conf`) and `/etc/nixpp/upgrade.json`. |
| `profiles/termuxpp/cache-public-keys.nix` | The signing keys of the binary cache the phones trust. |
| `profiles/termuxpp/tests.nix` | Invariants of the host configurations. |

Private settings come from `nixos-config-private` (`lib.termuxppSetup`, the
host's `secrets.sops.yaml`, the remote builders in `hm/termuxpp-builders.nix`).
Public configuration never embeds worker addresses, controller names or host
keys.

## Personal modules

`modules/home-manager/termuxpp/`:

| Module | Content |
| --- | --- |
| `appearance.nix` | Colors and styling properties. |
| `gpg.nix` | GnuPG setup for the phone. |
| `intents.nix` | Intent scripts that Home Assistant triggers (`nightly-update`, `sshd`, ...). |
| `nightly.nix` | The nightly maintenance job. |
| `mani.nix`, `yadm.nix`, `git-wiit.nix` | Workspace, dotfile and Git helpers. |
| `eza.nix` | The eza configuration. |

`rworker-nix` is termuxpp's `nix/home-manager/rworker.nix` (option
`nixpp.rworker.package`), not a module of this repository.

## Nightly maintenance

Home Assistant starts the job through the `nightly-update` intent (see
`modules/home-manager/termuxpp/intents.nix`). The job runs on Wi-Fi while the
phone is charging, and needs 512 MiB of free space.

The automation `automation.nightly_termux_update` starts it on p11 (after 02:00,
once it is charging with the screen off) and on zf10 and px5 (at 03:15). mp4 is
left out on purpose: upgrade it and run `nixpp gc --keep-generations 3` there by
hand, or old generations fill its storage. The intent arrives through the Home
Assistant app, so a phone where that app is signed out never starts the job.

The job builds the current `main` on a native ARM runner and switches to it
(`nixpp upgrade --rworker`; nixpp leases the runner through the rworker
controller with the phone's own key, evaluates and builds there, and releases
it, and each attempt has a 40 minute limit), so it does not wait for CI to
publish a signed cache pin. The phone needs no mesh: the lease section of
`/etc/nixpp/upgrade.json` (rendered from the same private values as the
bootstrap's `setup.conf`) names the controller. It never installs an older or
cached system: a failed attempt is retried within the 50 minute budget, and the
run fails when none succeeds. It then runs `nixpp gc --keep-generations 3` and
fast-forwards yadm. It syncs Atuin when signed in, then syncs and updates each
configured mani workspace. Git runs without prompting. The latest two runs are
logged under `~/.local/state/termuxpp-nightly/` in the guest. A failed run
(upgrade, gc or any later step) shows an Android notification that names the
failed steps and the log; the next successful run removes it. The outer Termux
layer is not upgraded with `apt`: it comes from the generation. A run that ends
without a `Result:` line was killed outright (on Pixels, Android's memory
limiter takes down the app with the run): the next run says so in its log and
result, and keeps that log as `killed-run.log`.

To check the readiness (the controller's restricted lease account must accept
the phone's key) without leasing or activating anything, run
`termuxpp-nightly-update --check`.

## Push Android clipboard text over SSH

Make sure the receiving machine's ssh-clipboard daemon is running and
incoming SSH can execute `~/.local/bin/ssh-clipboard` there. Create
`~/.config/ssh-clipboard/config.json` on the phone with a unique node ID
(generate one with `python3 -m uuid`) and an SSH alias whose host key you
have already verified.

```json
{
  "version": 1,
  "node_id": "8748b7d1-017b-44a4-96f2-9df43854681b",
  "node_name": "phone",
  "peers": [{ "name": "desktop", "ssh_command": "ssh desktop" }],
  "max_bytes": 1048576,
  "poll_interval_ms": 1000
}
```

From a visible TermuxPP session, start the phone peer in the foreground:

```sh
SSH_CLIPBOARD_TERMUXPP=1 ssh-clipboard daemon
```

The bridge reads text through `tpp clipboard get --text` at most once per second.
The first readable value establishes the baseline, then subsequent changes go
to the configured peers. Android can withhold the clipboard when TermuxPP
loses focus. The text API does not expose Android's sensitive-clipboard flag,
so stop the bridge before copying sensitive data. Use Ctrl+C to stop it.
The existing TermuxPP image-paste workflow handles images separately.

## Tasker

Scratch Tasker jobs on the phones entered the managed guest, ran local probes
and returned stdout, stderr and a deliberate exit status; the plug-in rejected
an executable outside its allowlisted directory. The setup is in termuxpp's
[Android integration](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-android-integration.md#tasker-execution).

## What the phone layer includes

- Shared portable Zsh settings and plugins, Atuin, direnv/nix-direnv, zoxide,
  vivid, bat, eza, fd and ripgrep.
- Host identity and prompt color. A usable fallback prompt works without an
  existing yadm checkout or `p10k.zsh`.
- The shared Linux Zsh core, including local yadm plugin/function loading and
  `zhj`. Generated startup files live in `~/.config/zsh-nix`, separate from the
  writable yadm configuration in `~/.config/zsh`. A managed root `.zshenv` also
  selects this configuration in nested shells and tmux.
- The shared Linux Neovim/LazyVim configuration, its Nix-managed plugins,
  Tree-sitter parsers, language servers and formatter dependencies. Terminal
  clipboard copies use OSC 52; pastes use the editor's current register rather
  than querying the Android clipboard. The guest selects `nixd` instead of
  `nil` (which crashed during on-device language-server startup), and includes
  `statix` for the shared Nix formatting configuration.
- Nix-managed tmux, Git, Python, rbw, SOPS, GnuPG, OpenSSH and standard shell
  tools. tmux optionally sources `~/.config/tmux/user.conf` after managed
  defaults.
- Operations tools: OpenStack clients, kubectl, kubecolor, Helm, Kustomize,
  k9s, kubeconform, kubectl-neat, OIDC login, stern, OpenTofu, Ansible,
  GitHub/GitLab clients, DNS/network tools, age and yq.
- Lightweight fzf integration rather than the desktop image/video preview
  closure, an intentional mobile-specific composition choice.
- A short writable `/tmp/run` runtime directory: Android's translated
  app-private paths can otherwise exceed Unix-domain socket limits.

## Migrating dotfiles

This is the declarative shell/package baseline, not complete feature parity:

- Native SSH host identities/daemon ports and read-only cache credentials
  remain owned by native recovery. No credentials are copied into the guest or
  Nix store.
- Existing dotfiles are migrated device-locally; they are not build inputs.
  Back up the guest home, copy tracked files from the native worktree without
  overwriting Home Manager links, and clone the yadm repository with
  independent objects and index. Set its worktree to the guest home, initialize
  its index with `git read-tree HEAD`, and preserve its upstream remote. Do not
  run the native bootstrap, activate Android-specific alternatives, or enable
  automatic alternative relinking over Nix-owned files.
- Copy the actual prompt and private shell additions only inside app-private
  storage. Reuse existing device credentials through runtime paths, never
  through Nix sources or the store.
- Put the original tmux configuration at `~/.config/tmux/user.conf`, retaining
  sibling keybinding/helper files. The desktop Linux Neovim module supplies the
  editor configuration; do not activate the native Android editor alternative.
- Android integrations, runtime authentication and full host acceptance need
  separate verification. Keep the native shell usable throughout.

For a guest whose user or home changes, back up runtime launchers, user
records and the yadm configuration first. Update `SESSION_USER`/`SESSION_HOME`,
`/etc/passwd`, `/etc/group` and the yadm worktree together, then activate the
matching generation. Keep the old home as a compatibility symlink for
historical generations and existing sessions. Do not change the Android app UID
or native recovery identity. Validate a fresh login with `id -un`, `$HOME`,
nested Zsh, yadm and the actual editor before considering the migration
complete.
