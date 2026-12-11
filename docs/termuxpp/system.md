# Building and deploying the phone systems

The guest system, `nixpp` and the activation protocol are documented in the
termuxpp repository ([Nix guest system](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-system.md),
[nixpp command](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nixpp-cli.md),
[activation](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-activation.md)).
This page holds what is specific to the hosts of this repository. For the
operational procedures (deploying, recovering, enrolling) use the `nixpp` skill.

## Outputs

`termuxppConfigurations.<host>.system` builds a host's guest system;
`packages.aarch64-linux.termuxpp-system-<host>` aliases it. Hosts: see
[README.md](README.md#hosts).

## Build on a native aarch64 rworker

Never build on the workstation or a phone. Build on a `gh-aarch64` lease and
push the whole closure to the S3 cache (generic procedure:
[Building guest systems](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-builds.md#build-on-a-native-aarch64-rworker)).
`rworker up` sets the lease up for the private S3 cache, private flake inputs
and a niks3 push token (opt out with `--no-credentials`):

```sh
rev=$(git rev-parse origin/main)   # a pushed nixos-config commit
w=$(rworker up --profile gh-aarch64 --ttl 2h --topic "termuxpp systems $rev" --json | jq -r .name)
rworker start "$w" -- "nix build --accept-flake-config -L --max-jobs 4 --cores 0 \
  --no-link --print-out-paths \
  github:pschmitt/nixos-config/$rev#termuxpp-system-p11 \
  github:pschmitt/nixos-config/$rev#termuxpp-system-zf10 > systems.txt \
  && nix path-info -r \$(cat systems.txt) | niks3 push --stdin"
rworker logs -f "$w"
rworker down "$w"
```

Then let the phones substitute (`nixpp upgrade`). To check that nothing in a
system's closure builds on `x86_64-linux`, use the derivation listing in the
generic page, with `.#packages.aarch64-linux.termuxpp-system-zf10`.

## Check

Run on a disposable build worker from this repository root, with its pinned
private input available. Do not evaluate or build these on the workstation.

```sh
nix build '.#termuxppConfigurations.zf10.system' -o zf10-system
nix build '.#termuxppConfigurations.p11.system' -o p11-system

nix eval --impure --option restrict-eval true \
  --option allowed-uris 'github: gitlab: https: git+https:' -I . --json --expr '
  let f = builtins.getFlake (toString ./.); in
  import ./profiles/termuxpp/tests.nix {
    inherit (f) inputs;
    systems = f.termuxppConfigurations;
  }'

nix develop --command nixfmt --check profiles/termuxpp/*.nix
nix develop --command statix check profiles/termuxpp
nix develop --command deadnix profiles/termuxpp
nix shell --inputs-from . 'nixpkgs#shellcheck' -c shellcheck modules/home-manager/termuxpp/scripts/*.sh
```

The scripts and checks of termuxpp's own modules (`nix/home-manager/scripts/`,
`checks.<system>.nixpp-system`, `nixpp-sops`) run in the termuxpp checkout, see
its [builds page](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-builds.md).

The invariants in `profiles/termuxpp/tests.nix` check guest identity and home,
host-specific colors, Linux package architecture, an empty native APT
dependency list and no systemd service startup.

## Per-host system settings

- `p11`: `system.launcherStub = "0x10000056e0"` (its runtime was bootstrapped
  with a launcher whose syscall stub sits there; see
  [Launcher updates](https://github.com/pschmitt/termuxpp/blob/main/docs/en/nix-native-prefix.md#launcher-updates)),
  and sshd runs only on the home Wi-Fi networks:
  `services.sshd.allowedSsidsFile` reads the `wifi/home-ssids` secret.
- `mp4`: slow storage; the thorough runtime check (`system.thoroughCheck`)
  takes about four minutes and is off.

## Private settings

- Cache: signing keys in `profiles/termuxpp/cache-public-keys.nix`; store,
  pin reader and credentials come from `nixos-config-private`. The phones use
  the read-only credentials rendered by SOPS (`hosts/<host>/secrets.sops.yaml`
  in `nixos-config-private`).
- Lease: `nixpp.upgrade.lease` (controller, host key, owner, key, profiles
  `gh-aarch64`) is built from `profiles/termuxpp/setup-values.nix`, the same
  values as the bootstrap's `setup.conf`. The phones reach no OpenStack worker
  and are on no mesh.
- Remote builders: Home Manager `nix.settings.builders` in
  `nixos-config-private` (`hm/termuxpp-builders.nix`), together with the SSH
  configuration, authorized identity and trusted host keys. Never in this
  repository.
- `rworker-nix` (termuxpp's `nix/home-manager/rworker.nix`): the controller
  alias is set in `~/.config/rworker-nix/local.conf` on the phone, not in the
  Nix configuration.
