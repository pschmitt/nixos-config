# Circus CI

[Circus](https://github.com/manic-systems/circus) evaluates and builds the
configured repositories. Circus Extras hosts the dashboard, handles GitHub
webhooks, posts build statuses and PR summaries, and runs the autoscaler
integrations. See [Circus Extras](https://github.com/pschmitt/circus-extras).

## Layout

| Host | Units | Notes |
| --- | --- | --- |
| rofl-15 | `circus-server`, `circus-evaluator`, `circus-queue-runner`, `postgresql`, nginx | `default.nix` |
| rofl-14, rofl-15, rofl-16 | `circus-agent` | `agent.nix` |
| GitHub Actions (opt-in) | ephemeral ARM and KVM agents | [Native worker workflow](../../.github/workflows/circus-native-stock.yml) |
| rworker (on demand) | up to two x86_64 QEMU `circus-agent`s for delayed ARM overflow | `hosts/rworker-circus-qemu` |

Server, evaluator and queue-runner must share one Nix store, so they run on
one host. The server's `/nix-cache/` reads `.drv` files from the local Nix
database, and the queue-runner reads them from disk. The evaluator has no
remote-store option.

The queue-runner never builds: `workers = 0` and `local_systems = []`, enforced
by an assertion (`services.circus.allowLocalBuilds`). Every build goes to an
agent.

| Endpoint | Where | Access |
| --- | --- | --- |
| `https://circus.brkn.lol` | nginx, rofl-15 | Kanidm SSO |
| `https://circus.brkn.lol/api/v1/webhooks/` | nginx, rofl-15 | public, HMAC (`githubWebhook.enable`) |
| `https://circus.rofl-15.vpn.brkn.lol/nix-cache/` | nginx, rofl-15 | NetBird and Tailscale addresses only |
| `circus+tls://circus.rofl-15.vpn.brkn.lol:8443` (agent RPC) | queue-runner | trusted tailnet interfaces only |
| `127.0.0.1:3000` | circus-server | local |

Sign in to [the build dashboard](https://build.brkn.lol/) through Kanidm
OIDC. On homelab servers and workstations, `circusctl` opens an SSH tunnel to
the local API and reads the "API Token" field from the `circus.brkn.lol` rbw
entry. Use `CIRCUS_URL` and `CIRCUS_API_KEY` or the equivalent CLI flags for
another server. Dashboard sessions use secure cookies over TLS.

## Evaluation

The evaluator is pure and restricted, like nixbot (`restrict_eval`,
`pure-eval = true`, IFD allowed). With an impure evaluator, the lazyvim-nix
Home Manager module stats `/home/<user>/.config/nvim/lua/plugins` at
evaluation time (`pfassina/lazyvim-nix`, `nix/module.nix`), so hosts with the
nvim module failed with EACCES. The unit also runs with `ProtectHome`.

Nix never repacks the evaluator's git cache
(`/var/lib/circus-evaluator/.cache/nix/tarball-cache-v2`) and keeps one fd per
pack. Past fd 1023 the evaluator aborts with `bit out of range 0 - FD_SETSIZE`
and strands its running evaluation, which Circus requeues only after
`git_timeout + nix_timeout + 5 min` (75 min). `circus-evaluator-git-cache-repack`
(hourly, and before every evaluator start) rolls the packs up with
`git repack -d --geometric=2`. The cache has no refs, so never run a
reachability-based repack (`git gc`, `repack -a -d`) on it without
`--keep-unreachable`.

## Resources (rofl-15: 62 GiB, 32 cores)

| Unit | Limit |
| --- | --- |
| `circus-evaluator` | One 24 GiB worker and one evaluation at a time. `MemoryHigh` 26G, `MemoryMax` 30G, `CPUQuota` 800% |
| `circus-queue-runner` | `MemoryMax` 4G, `CPUQuota` 200% (verifies and signs agent outputs) |
| `circus-server` | `MemoryMax` 2G |
| `circus-agent` (each) | 4 builds, 4 cores each; the queue-runner skips a builder above 60% PSI |

Agent builds run in the Nix daemon's cgroup. The slot limits and PSI threshold
leave capacity for other services on the build hosts.

## Secrets (host SOPS files)

| Key | Host | Source |
| --- | --- | --- |
| `circus/admin-api-key` | rofl-15 | generated |
| `circus/users/pschmitt-password` | rofl-15 | dashboard password (rbw `circus.brkn.lol`) |
| `circus/cache-signing-key` | rofl-15 | generated, public key in the private host config |
| `circus/webhook-encryption-key` | rofl-15 | generated |
| `circus/github-webhook-secret` | rofl-15 | the GitHub App's webhook secret |
| `circus/agent-join-token`, `…-sha256` | rofl-14, rofl-15, rofl-16 | generated |
| `circus/github-app/app-id`, `circus/github-app/private-key` | rofl-15 | GitHub App `circus-pschmitt` (id, PEM key) |
| `circus/github-status-token` | rofl-15 | only without `githubApp`: fine-grained token, commit statuses read/write on `pschmitt/nixos-config` |
| `circus/s3/access-key-id`, `circus/s3/secret-access-key` | rofl-15 | private `tofu/circus-cache.tf` output |
| `circus/github-dispatch-token` | rofl-15 | only without `githubApp`: fine-grained token, actions read/write on `pschmitt/nixos-config` |

## Opt-in parts

Each needs its secret first; a missing SOPS key fails activation.

- `services.circus.githubStatuses.enable`: commit statuses, as the GitHub App
  with `githubApp.enable`, else with `circus/github-status-token`.
- `services.circus.githubApp.enable`: the GitHub App `circus-pschmitt`
  (statuses write; contents and metadata read; pull requests read/write;
  installed on `pschmitt/nixos-config` and the configured public repositories).
  `circus-github-token.timer` mints an installation
  token every 45 minutes (the installation is looked up via
  `GET /repos/<githubApp.repository>/installation`) into
  `/run/circus-github-token/token` (root:circus-github-token, 0440). The
  Extras status and PR reporting read that file at request time. Private GitHub
  repositories use the rotating credential through a helper scoped to the
  configured repositories. A failed mint keeps the previous token. Monit
  restarts the minter when the token is older than 70 minutes.
- `services.circus.githubWebhook.enable` enables pull-request evaluations.
  Circus Extras verifies the App's HMAC, selects the repository and passes
  eligible events to the upstream Circus API. Extras keeps one summary comment
  current for the PR head.
- `services.circus.s3Upload.enable` makes agents upload outputs to the bucket
  and prefix declared in the host config. With uploads disabled, outputs
  stream to the queue runner.
- `services.circus.rworkerPool.enable`: ephemeral agents on rworkers. The
  autoscaler on rofl-10 (private `services/rworker-circus-pool.nix`) polls
  the circus-extras demand API over the tailnet. The native x86 pool launches
  up to two VMs with eight jobs per VM when more than eight compatible
  builds are ready for two minutes. ARM QEMU overflow has one VM with two
  jobs. It launches for more than one eligible job once those jobs have
  waited ten minutes and no matching native ARM capacity is available.
  Extras checks connected native capacity and in-flight GitHub launches before
  requesting a QEMU VM. Both VM limits include draining workers.

  Pool workers get the `rworker-pool` join token through their user data.
  The autoscaler starts draining after 15 minutes idle even with queued
  builds. It also drains idle workers at five days of age or below 5 GiB
  of free writable store space. Removal requires two quiet minutes and no
  assigned jobs. The worker image triggers Nix GC below 20 GiB and targets
  50 GiB free.
- `services.circus.githubActionsAgents.enable` lets Extras dispatch up to four
  GitHub ARM runners with two builds each. Trusted branch builds and approved
  same-repository PR heads can use native ARM. Only trusted branch builds can
  use QEMU overflow. The worker installs the agent at
  the `circus` revision in `flake.lock`, because agent and queue-runner must
  speak the same protocol version.
- `services.circus.githubActionsAgents.kvm.enable` lets Extras dispatch up to
  two GitHub x86 runners with one KVM build each. Trusted branch builds and
  approved same-repository PR heads can use this pool. The workflow connects
  over NetBird and checks that KVM is available before joining Circus.

## Effects (`services.circus.effects`)

`circus-effects` runs the flake's push effects with `nbo effects run` in the
same sandbox and with the same secrets format as nixbot. It resolves the ISO
and worker image store paths for the current `main` commit and checks the Circus
cache once a minute. Each effect can run as soon as its own artifact is
cached or restored from S3 into the local Nix store. A commit check immediately
before publishing prevents an older commit
from replacing a newer artifact.

- Effects respect `after` dependencies, `lock` and `when.changed`. The runner
  records completed effects per commit in `/var/lib/circus-effects`.
- `dryRun = true` logs the effects that would run and tracks them separately
  from live publishing.
- The publisher discovers effects through `herculesCI.onPush.publish`. Check
  results in the journal and in the `circus-effects/<effect>` commit statuses.

The effects' inputs (ISOs, images) are fetched by rofl-15's Nix daemon through
the local Circus HTTP cache. The effects module registers that substituter
and trusts the configured Circus signing key.

The LAN mirror polls Git for the current `main` commit and resolves each
configured host's successful output through Circus over NetBird. It fetches
the signed closure through Nix and keeps its previous GC root while a new
build is pending or a fetch fails.

## Disable or remove

Disable: remove `../../services/circus` from `hosts/rofl-15/default.nix` and
`../../services/circus/agent.nix` from `hosts/rofl-14/default.nix` and
`hosts/rofl-16/default.nix`. The database stays in PostgreSQL on rofl-15
(`circus`), preserving build history.
