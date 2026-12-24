---
name: circus-build
description: Queue, prioritize, and monitor Circus builds of local or pushed NixOS configurations, especially aarch64 phone configurations on GitHub ARM runners. Also use to diagnose Circus CI problems - PR checks missing or stuck, builds waiting for hours, update PRs that never auto-merge, evaluator crashes - before touching Circus or circus-extras.
---

# Circus builds

Use the `nixos-config` project's `main` jobset for phone configurations.
The phone guest closure is `termuxppConfigurations.<host>.system`.
Standard NixOS host closures use `nixosConfigurations.<host>.config.system.build.toplevel`. Resolve the requested phone host names from the configuration or
the private brkn-infra skill. For uncommitted changes, use the rworker skill. For a requested
pushed revision, verify it is reachable from remote `main` before using the
trusted jobset.

## Ground rules

- Circus runs **stock** (`manic-systems/circus`, pinned in `flake.lock`).
  Never fork, patch or vendor it. Missing behavior goes into
  [circus-extras](https://github.com/pschmitt/circus-extras) on top of the
  Circus API (see its `AGENTS.md` and `docs/stock-circus-migration.md`).
- When a circus-extras controller owns a problem (the priority nudger for
  starvation, the webhook router for deliveries, the autoscaler for pools),
  fix the controller, deploy it, and let it drain the queue. Do not
  hand-bump builds or edit rows as a stopgap: bumps cannot be undone and
  hide whether the fix works.
- Read the Circus database freely for diagnosis. Write to it only for what
  the API cannot do, after the user agreed, and record any lasting use in
  circus-extras `docs/stock-circus-migration.md`.
- Layout, units, endpoints and resource limits are in
  `services/circus/README.md`; the jobsets are in
  `services/circus/projects.nix`. Do not repeat them here.

## API access

Find the API access details in `services/circus/README.md` in the NixOS
repository. If the public endpoint redirects to the Kanidm sign-in, use an SSH
local forward to the Circus server's loopback listener. If already on the
server, use loopback directly. Follow secret-hygiene and rbw when retrieving
the API key. Pass it through `CIRCUS_API_KEY` for `circusctl`, or feed the
Bearer header to curl on stdin with `--header @-`. Keep tracing off and
scope credentials and any SSH forward to this task.

The API paths below are relative to `/api/v1`.

1. Find the project and jobset IDs with `GET /projects` and
   `GET /projects/<project-id>/jobsets`. Check existing evaluations with
   `GET /evaluations?jobset_id=<jobset-id>`. Reuse an evaluation for the
   exact SHA with the requested jobs already queued, running, or successful,
   or one that is still evaluating that SHA. Follow pagination where needed.
2. If a fresh evaluation is needed, use
   `circusctl --json evaluations trigger --jobset-id <jobset-id> --commit-hash <sha>`.
   The API equivalent is `POST /evaluations/trigger` with JSON fields
   `jobset_id` and `commit_hash`. Save the returned evaluation ID. A manual
   trigger evaluates the whole jobset and can queue other uncached jobs. It
   answers 409 when that jobset already has an evaluation for the commit.
3. Check `GET /evaluations/<evaluation-id>` and find the requested builds with
   `GET /builds?evaluation_id=<evaluation-id>&system=aarch64-linux&job_name=<job>`.
   Use `hosts.<host>` for NixOS or `packages.aarch64-linux.termuxpp-system-<host>`
   for a pushed phone guest.
   If a job is absent after evaluation completes, check the evaluation
   detail and job history for an error or a reused build for that revision.

## Priority and builder

Bump only builds the user explicitly asked for, never as a fix for a queue
problem (see Ground rules). For a pushed revision, bump each requested
pending host build and its pending prerequisite builds once. Skip the bump
when the user asks for normal priority. Walk
`GET /builds/<build-id>/dependencies` and deduplicate IDs across the
requested hosts. Recheck state before running
`circusctl builds bump <build-id>` or `POST /builds/<build-id>/bump`.
A bump adds 10 priority points. Higher-priority ready work is considered
first, subject to matching capacity. Running work continues, and a build
that starts during the bump can be left alone.

The queue-runner can dispatch eligible `aarch64-linux` jobs from the
trusted jobset to the GitHub ARM pool. Let Circus dispatch the workflow.
Priority affects queue order. Builder selection follows pool eligibility,
capacity and fallback policy, so check the assigned builder before
reporting where it ran.

Return the commit, evaluation and build links, priority changes, and
current status for each requested host. If asked to wait, track the selected
builds to their terminal states and report the output store paths or the
specific failed prerequisite. Keep the operation build-only unless the
user also requests deployment.

## Troubleshooting

### Diagnosis toolkit

- Database on the Circus server: `sudo -u postgres psql -d circus`. Useful
  tables: `evaluations` (status, `pr_number`, `source_scope`,
  `superseded_by`, `error_message`), `evaluation_source_heads` (last
  accepted commit per jobset and scope), `jobsets` (`only_build_latest`,
  `check_interval`), `builds`, `builder_sessions` (`current_jobs`).
  Database times are UTC; `journalctl` prints the host's local time.
- Units: `circus-server`, `circus-evaluator`, `circus-queue-runner`, and the
  `circus-extras-*` services and timers (`systemctl list-units 'circus*'`).
  The GitHub webhook router is `circus-extras-github-webhook`; its spool is
  `/var/lib/circus-extras-github-webhook` (normally empty).
- Reading Circus code: clone `manic-systems/circus` at the `flake.lock` rev
  into the scratchpad (`git clone --filter=blob:none`, then check out the
  rev). Do not use `nix flake archive` or `builtins.getFlake` on
  nixos-config for this: it fetches every input.
- GitHub side: `gh pr view <n> --json statusCheckRollup` for the checks, and
  the GraphQL `HeadRefForcePushedEvent` timeline for each push's
  before and after commits.

### Tracing a red evaluation to its root causes

Most red tiles are `dependency_failed` fallout. List the builds of the
commit whose status is not `succeeded`, `pending`, `running`, `cancelled`
or `dependency_failed` (join `builds` to `evaluations` on
`commit_hash LIKE '<sha>%'`): that leaves the few real roots. For a
`cached_failure` root, find the last `failed` row with the same
`drv_path` and read its `log_path` (`sudo tail -c 4000`, strip ANSI).
Feed SQL from a scratch file (`scp` it, `psql -f`) rather than quoting
it through `ssh`. Evaluations superseded by a newer push show their
builds as `cancelled`; judge the newest commit only.

### Known quirks
Stale evaluator locks ("lockfile at ...") and "undeclared paths" upload failures: [failures](references/failures.md).

**A PR shows only `circus / android` (no homelab, cloud, workstations,
assets, aarch64-pkgs), and nix-update auto-merge waits forever.** The five
other nixos-config jobsets set `only_build_latest`. For those, stock Circus
accepts a pushed commit only when the webhook's `before` equals
`evaluation_source_heads.commit_hash` for that jobset and scope
(`change-request:<n>` or `branch:main`). `android` has it off, so it keeps
evaluating. One lost or out-of-order webhook breaks the chain, and every
later push of that PR is rejected. GitHub never redelivers a failed webhook.
Seen on 2026-12-07, when `circus-server` answered 502 during a Renovate
rebase burst. Branch scopes heal themselves because the evaluator polls
branches without the check; PR scopes never do.
- Check: compare the jobset's `evaluation_source_heads` row for
  `change-request:<n>` with the PR's push history.
- Prevention: the webhook router spools deliveries and forwards them one at
  a time, in order, retrying while Circus is down (circus-extras
  `github_webhook.py`). If the problem comes back, look there first: a
  non-empty spool, dropped-delivery log lines, or concurrent forwarding.
- Recovery of an already wedged PR needs the stored head set to the PR's
  current head, which is a database write (ask first). A manual
  `evaluations trigger` for the head commit may produce the missing checks,
  but it does not repair the chain, and this is untested for PR-only
  commits.

**`main` lags behind after a burst of merges.** Same check: concurrent or
out-of-order push webhooks get rejected. The evaluator's branch polling
catches up, but it runs one evaluation at a time (a few minutes per jobset,
six jobsets), so a burst queues for a while. Wait for it instead of
triggering evaluations by hand.

**PR ARM builds wait for hours.** PR `aarch64-linux` builds go only to
native GitHub ARM workers. QEMU overflow is allowed only for approved PRs
(a maintainer review, or letting the workflows run). Branch builds rank
ahead of PR builds. The priority nudger gives PR builds one bump after
30 min, or after 10 min when the evaluation has three builds or fewer
left. Pool size is `services.circus-extras.autoscaler.nativeArm.maxWorkers`.
The assignment trigger reclassifies builds only on insert or update. After
a policy change, pending rows need a no-op update to pick it up (database
write, ask first).

**x86 agents idle while ARM builds queue.** Stock Circus sorts pending
builds by required features, and ARM builds carry more of them, so ready ARM
work starves x86. The circus-extras priority nudger (a timer on the server)
compensates. Fix it there, not by bumping.

**An ARM build has been running for 45+ minutes with no log output.** It is
usually not stuck. Before each build the queue-runner streams the whole
`.drv` closure (about 1.7 GiB for a NixOS system) to the agent in 1 MiB
chunks, one at a time. Over the VPN to GitHub runners that takes 45-55 min
per system build. Measure the `nix-store --export` throughput on the server
before declaring a hang. The real fix would be upstream; ask before filing.
If no ARM or KVM build runs at all, see [workers cannot join](references/workers-cannot-join.md).

**The evaluator aborts with `bit out of range 0 - FD_SETSIZE`.** This is
git-cache pack exhaustion; see "Evaluation" in `services/circus/README.md`
(repack timer, never `git gc` that cache).

**A dependency update PR is green but not merged.**
- Renovate PRs automerge only where `renovate.json` says so (all
  container images; `depType=automerge` annotations). Everything else
  waits for a person or the `merge-prs` skill.
- `nix-update-patch` PRs merge through `nix-update-merge.yaml` →
  `merge-checked-updates.py` → `auto-merge-nix-update.sh`, which needs
  passing `circus / homelab` and `circus / aarch64-pkgs` checks plus the
  `Lint` and `pr-systempackages-diff` checks. If a jobset never reports, see
  the first quirk.

**Builds that only the cache can provide fail on pool workers
(declaroid's `requireFile` APKs: "is not in the Nix store").** circus-agent
builds through its own `nix-daemon --stdio` with `--option
extra-substituters`, and the system daemon then uses that proxy's list:
`/etc/nix/nix.conf` plus the Circus cache. A pool worker's private S3 cache
lives only in the daemon's runtime config, so it drops out unless the agent
reads it too (`hosts/rworker-circus`: `circus-join` writes
`/run/circus-agent-nix/nix.conf`). Seen on 2026-12-10.
- Check: as the agent, `sudo -u circus-agent nix-store -r --dry-run OUT
  --option extra-substituters https://circus.rofl-15.vpn.brkn.lol/nix-cache/`
  must say "will be fetched", and the path must be in S3
  (`nix path-info --store 's3://…' OUT`).
- Restarting the bundle alone does not retry its failed inputs: restart the
  failed input builds of the newest evaluation first, then the bundle.

**A check fails in every new evaluation, but each failure takes 0 s.** The
build status is `cached_failure` ("derivation is in failed paths cache").
Circus does not retry a derivation that failed once, so a single flaky run
(for example a VM test that hung once) stays red in every evaluation that
evaluates the same `.drv`. Seen on 2026-12-09 with `rworker-boot`.
- Check: list the job's builds by `started_at` and find the last row whose
  status is not `cached_failure`. Its log has the real error. Find the
  change that caused it by diffing the inputs between that evaluation and
  the last success.
- Fix: if the inputs did not change anything relevant, restart the build
  from the **newest** evaluation (`circusctl builds restart <build-id>`).
  If you restart an older build, a newer evaluation supersedes it, and the
  build is cancelled after a few seconds ("superseded by evaluation …").

**Every workstation fails after a flake.lock update, on a Hyprland
plugin (`hypr-dynamic-cursors`, `hyprgrass`: missing
`hyprland/src/...hpp`, undeclared `g_p...` globals).** The plugins follow
our `hyprland` input, and Hyprland main renames internals often, faster
than the plugins catch up. Seen on 2026-12-20 (managers/ namespace
refactor). This is a flake-input problem, not a Circus one.
- Check: diff `.nodes.hyprland.locked.rev` and each plugin's rev between
  the last green flake.lock and the current one; GitHub's compare view
  shows the refactor.
- Fix: pin `hyprland` (and every plugin that moved with it) to the last
  revs that built, by rev in the input URL with an unpin note, and relock
  on a build host. A plugin's old rev is then usually still cached.

**Builds are `aborted` with "drv is no longer in the store".** Nix GC on
the Circus server removed the `.drv` between evaluation and dispatch
(seen on 2026-12-18 with declaroid: evaluated at 16:38, dispatched the
next morning). `circusctl builds restart` refuses aborted builds ("not in
a restartable state"), and re-instantiating the drvs alone does not help.
- Fix: restart the whole evaluation through the API, which circusctl
  does not expose: `POST /evaluations/<evaluation-id>/restart`, with the
  Bearer header fed to curl on stdin (`--header @-`).
- The real result of the build (often a genuine failure) appears only
  after the restart.

**`nar/<hex>.nar.zst` does not exist in binary cache `http://127.0.0.1:3000/nix-cache` although Circus has the path.** A daemon
cached a narinfo that Circus replaced on re-upload (not a GC). See
[references/stale-narinfo.md](references/stale-narinfo.md) (also: effects stuck waiting for a GCed artifact).

### Keep this current

Add new Circus quirks to `references/failures.md` (symptom, cause, check, fix); remove obsolete ones.
