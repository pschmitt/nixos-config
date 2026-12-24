# Circus failures with a known cause

**Every evaluation of a project fails with "lockfile at
.../refs/circus/pr/N.lock might need manual deletion ... File exists".** The
evaluator crashed during a fetch and left an empty Git lock behind; all later
evaluations of that repository, `main` included, stop there. Seen on
2026-12-24.
- Check: `sudo find /var/lib/circus-evaluator -path '*.git/*' -name '*.lock' -type f`
  on the Circus host. A stale lock is 0 bytes, older than the evaluator's
  current start and unused (`fuser`).
- Fix: delete that lock, then restart the newest failed evaluations with
  `POST /api/v1/evaluations/<id>/restart`.

**A build succeeds, then fails with "uploaded NAR references undeclared
paths".** The output names store paths of its build graph that Nix does not
record as references, usually because the derivation discards string context
on purpose. Circus rejects those since 2026-12-22.
- Check: `grep -rlaF <hash>` in the output shows which file names the path.
- Fix: if the path is needed at runtime, keep its context. If not, set
  `__structuredAttrs = true; unsafeDiscardReferences.out = true;` on the
  derivation; Circus then skips the check for that output.
