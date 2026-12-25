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
- Since 2026-12-25 the evaluator removes such locks when it starts, and the
  usual crash behind them (Nix 2.34 `select()` aborting past 1023 open files,
  `__fdelt_warn` in `coredumpctl info`) is patched in
  `services/circus/default.nix`. A new crash is therefore a different bug:
  read its stack trace first.

**A build succeeds, then fails with "uploaded NAR references undeclared
paths".** The output names store paths of its build graph that Nix does not
record as references, usually because the derivation discards string context
on purpose. Circus rejects those since 2026-12-22.
- Check: `grep -rlaF <hash>` in the output shows which file names the path.
- Fix: if the path is needed at runtime, keep its context. If not, set
  `__structuredAttrs = true; unsafeDiscardReferences.out = true;` on the
  derivation; Circus then skips the check for that output.

## An ARM package fails its tests only sometimes

When no native ARM runner is free, `aarch64-linux` builds overflow to a QEMU
user-emulation worker. There a missing program "starts" (and exits with 127),
and `/proc/<pid>` shows QEMU, so tests of process handling fail although the
package is fine. Signs: the build took an hour instead of a minute, and an
earlier native build passed. The failure is cached, so every PR shows it.
Do not patch single tests: let the package skip its tests on an emulated
builder (`postBuild` in tmux-harness's `flake.nix`), then bump the input and
rebase the PRs.
