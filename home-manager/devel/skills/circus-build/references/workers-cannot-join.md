# GitHub workers cannot join

**No ARM or KVM build runs at all, while GitHub worker runs stay
`in_progress` for hours.** The workers cannot join. Look for `join failed`
in a finished or cancelled run's log
(`gh run view <id> --log`; a live run shows none). `proto mismatch:
runner=circus-proto/N agent=circus-proto/M` means the server and the agent
come from different Circus revisions. Seen on 2026-12-22, when the workflow
still hardcoded the agent revision; it now reads it from `flake.lock`.
- Workers started before the server was deployed keep the old agent and
  occupy the pool until their 6 h limit. Cancel those runs; the capacity
  controller starts new ones.
- If it comes back, compare the `circus` revision in `flake.lock` on `main`
  with the one deployed on the server, and deploy the server.
