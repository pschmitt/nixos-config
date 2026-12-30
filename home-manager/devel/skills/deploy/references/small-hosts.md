# Small hosts that build locally

Some hosts are too small to build their own upgrade: small cloud VMs (for example aarch64 with
1 vCPU and a few GB of RAM) with no remote builders (`nix config show | grep -E '^(builders|max-jobs) '`
shows an empty `builders`). When the bump brings an uncached derivation (a fresh project commit with
Rust or npm builds), `nixos-upgrade` there compiles it on one core for half an hour or more, or
gets killed. Check before restarting, not after (2026-12-09, Monarch: one such upgrade was stopped
after 15 minutes of downloading toolchains).

For those hosts, build the system first on a native runner of the host's architecture and push it:

```bash
w=$(rworker up --profile gh-aarch64 --ttl 2h --topic "<host> system closure" --agent-id "$ID" --json | jq -r .name)
rworker start "$w" --topic "build <host> toplevel" -- 'nix build --accept-flake-config -L --max-jobs auto -o ~/sys "github:pschmitt/nixos-config/<full commit sha>#nixosConfigurations.<host>.config.system.build.toplevel" && nix path-info -r ~/sys | niks3 push --stdin > ~/push.jsonl; echo PUSH_RC=$?'
rworker wait "$w" JOB        # in the background
rworker down "$w"            # after PUSH_RC=0
```

Then restart `nixos-upgrade` on the host: it only substitutes and switches (about a minute). Use the
**full** commit SHA of the pushed `nixos-config` commit; a GitHub flake ref with a wrong or short
hash fails with HTTP 422. `gh-x86_64` is the counterpart for small x86-64 hosts. Do not use
[`scripts/deploy-input.sh`](../scripts/deploy-input.sh) for these hosts: it restarts the upgrade right after the push. Bump,
commit and push by hand (steps 2 to 4), build as above, then restart. See the `rworker` skill for
`gh-aarch64` leases.

The full `toplevel` of the OCI hosts (oci-*) does not build on GitHub runners: the
`oracle-cloud-agent` RPM fetch from `yum.eu-frankfurt-1.oci.oraclecloud.com` fails there, so the
build stops at `etc` and `nixos-system-*` (2026-12-16, oci-03). That RPM is fixed-output and
already in the host's store, so build only what the bump changed: take the `.drv` paths of the
project's package and its unit from the failed `build.log` (for monarch `monarch-<version>.drv`
and `unit-monarch.service.drv`), then on the worker
`nix build --accept-flake-config --keep-going --no-link --print-out-paths <pkg.drv>^out <unit.drv>^out > ~/out`
and `nix path-info -r $(cat ~/out) | niks3 push --stdin`. The host builds the few small
remaining derivations itself in about a minute. Run commands on a lease with
`rworker ssh <name> -- '<cmd>'`; `rworker exec` creates a new ad-hoc VM instead.
