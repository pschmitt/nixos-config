# Stale narinfo after a Circus re-upload

**Effects (or agent builds) fail with `file 'nar/<hex>.nar.zst' does
not exist in binary cache 'http://127.0.0.1:3000/nix-cache'` and "some
references of path ... could not be realised", although Circus has the
path.** Stock Circus upserts `narinfo_cache` on every upload of a path
and points it at the new NAR key; the old key then 404s. A Nix daemon
that cached the earlier narinfo keeps asking for the dead key. Not a GC.
Seen on 2026-12-20 (hm-putter.json under termuxpp-system-mp4). Since
then the Circus consumers set `narinfo-cache-positive-ttl = 600`, so it
heals within 10 minutes.
- Check: compare the URL in `curl .../nix-cache/<hash>.narinfo` with
  the `NARs` row for that hashPart in `/root/.cache/nix/binary-cache-v8.sqlite`
  on the consumer (read it with `python3`, no `sqlite3` there).
- Fix for an immediate retry: delete that cache's rows from the `NARs`
  table (only local lookup cache).
- The `cache.rofl-10`/`cache.rofl-16` "does not exist" warnings next
  to it are fallbacks and harmless.

## Effect waits forever: "Waiting for the artifact in the Circus cache"

- Cause: an agent-built output is uploaded by the agent and marked handled,
  so the queue-runner never pushes it to S3. It lives only in the Circus
  server's store, which GC clears after a day. Later evaluations reuse the
  build, so nothing rebuilds it, and Circus answers 404 for its narinfo.
- Prevention: since circus-extras 9fa90a9 the effects runner realises every
  pending artifact under a GC root in `/var/lib/circus-effects/gcroots`,
  substituting it when it is gone.
- Check: `nix-store -r --dry-run OUT` on the server; "don't know how to
  build" means no cache has it (seen with the ISOs on 2026-12-21).
- Fix: rebuild it on the server, e.g. a detached `systemd-run nix build
  --out-link ... 'github:pschmitt/nixos-config/<sha>#circusJobs.images.<job>'`;
  the runner then roots and publishes it.
