---
name: secret-hygiene
description: Keep secret values out of tool calls, tool output, transcripts and logs. Use before running commands that may print credentials (Home Assistant config, process lists, environment dumps, rbw, SOPS diffs, openstack, journalctl, browser snapshots) or when handling any password, token or key.
---

# Secret hygiene

Keep secret values out of everything you can see or log: tool-call arguments, tool output, files the tools echo back (e.g. code passed to a browser tool is repeated in its output), transcripts and chat. Pass them by file, stdin, environment or a one-shot local channel instead, and mask them when diffing or listing.

## Commands that caused past leaks

Use the safe form:

- Home Assistant: never read `.storage/core.config_entries`, `.storage/auth` or `secrets.yaml`, and never `rg`/`grep` `/mnt/ha` without `-l` or a `--glob '!...'` that excludes them. Use `zsh -lc 'zhj hass::config-entries [--domain X]'` (key names only) and `zhj hass::check-config` instead of `ha core check`. Filter `ha core logs`/`ha apps info` with `jq` or `grep -v` on named fields.
- Processes: no `ps aux`, `ps -ef`, `pgrep -a`, `top` in batch mode, or `/proc/*/cmdline` (full arguments can contain signed URLs and `--passwd` values). Use `uptime` or Monit for load, `pgrep -l NAME` / `pgrep -c NAME` for process names/counts, or `ps -o pid,etime,comm -p PID` for a known PID.
- Environment: no bare `env`, `printenv`, `export` or `set` (they print `SOPS_AGE_KEY`); name the variable you need.
- Tokens: never print any part of one, not even a derived "name". Splitting on `:` (`${tok%%:*}`) assumes the Rancher `name:secret` format and prints the whole token for formats without a colon, such as Kubernetes ServiceAccount JWTs (a cluster-admin token leaked this way). To test a token, send it from a header file and print only the HTTP status (`curl -s -o /dev/null -w '%{http_code}' -H @<(printf 'Authorization: Bearer %s\n' "$tok") URL`); report a length, a hash or a public name you validated against the expected format.
- Vault: no `rbw ... --json/--raw` without a `jq` field selection; prefer the redacted `rbw` MCP. Never `source` an env file to test it.
- Copying a secret into another store (`gh secret set`, `glab variable set`): pipe it, never pass it as an argument, and guard the pipe. Without `pipefail` a failed `sops -d` still runs the setter, which stores an empty secret. Use a subshell with `set -euo pipefail`, read the value into a variable, refuse it when empty, then `printf %s "$value" | gh secret set NAME -R OWNER/REPO`. The SOPS age key comes from `ssh-to-age --private-key -i ~/.ssh/id_ed25519` in that subshell's environment.
- Writing into SOPS: never pipe into `sops set`. Even with `pipefail`, a failed stage upstream (a `jq` error, an empty decrypt) still hands the setter an empty value, and it overwrites the secret. Write the value to a file in a `0700` temp dir, validate it (non-empty, expected JSON keys), then `sops set --value-file FILE PATH VALUE_FILE`, and compare the key's hash before and after.
- Tofu outputs: `tofu output` / `just tofu-remote HOST output` of a sensitive output prints the secret. Never show, `grep` or `jq` it to the terminal without a field selection. Redirect it to a file in a `0700` temp dir, extract the field with `jq -r` into another file, and print only structure, lengths or hashes.
- Diffs: `git diff`/`git show` on SOPS files decrypt through textconv; add `--no-textconv`. This includes a path-less `git diff`, `git show HEAD` or `git log -p` while a SOPS file is modified or in the commit: the decrypted context lines around your change are printed too (2026-12-09: checking a one-key `sops set` with a bare `git diff` exposed two neighbouring passwords). The same goes for `git show` of a commit that touched a `*.sops.yaml` (2026-12-19: a `git show` after rotating the restic key printed the old private key as a removed line), `git log --patch`/`-p -N` and the `ansible-stuff` repo, which has the same textconv driver. To check a SOPS edit, use `git diff --stat`, then `sops -d --extract '["KEY"]'` for the non-secret key you changed. `ansible --diff` prints rendered credential templates.
- Kubeconfigs: never print a user entry's values, including `exec.args` (`--oidc-client-secret=...`), `exec.env`, `auth-provider.config`, tokens and `*-data`. To inspect structure, print key names only (`.users[] | {name, user: (.user | keys)}`) or test for a flag's presence (`any(.user.exec.args[]?; startswith("--oidc-client-secret"))`), never `select(test("^--"))` (2026-12-03: printed an OAuth client secret).
- Discarding a decrypting command's output in zsh: `sops decrypt ... 2>&1 >/dev/null | head` does **not** discard stdout. zsh's MULTIOS sends it to `/dev/null` and into the pipe (2026-12-03: a cluster-admin client key was printed this way). Write `sops decrypt ... > /dev/null` and look only at the exit status, or redirect stderr to a file and read that, or run the line with `bash -c`.
- Key names of a SOPS file: `sops decrypt --output-type json FILE | jq -r 'paths(scalars) | join("/")'`. Never filter decrypted YAML with `sed`, `grep`, `awk` or `head`: block scalars such as private keys continue on lines the filter cannot tell apart (2026-12-11: listing key names with `sed` printed two phones' SSH host private keys). `agent-secret-guard` blocks such pipes.
- Decrypted secrets and rendered secret templates: never print any part of one, not even with letters and digits masked (`tr`, `sed`): the punctuation and its positions are part of the secret. To debug a file that does not parse, print only `jq empty` / parser errors, lengths, line counts, key names and hashes (2026-12-03: masking a slice of a rendered sops template exposed the special characters of an OpenStack password).
- CLIs: `openstack ... --long` (use `-c` columns), `set -x`/`bash -x` around anything that handles secrets, and `browser_snapshot` while a login form is open (fill with `browser_fill_secret`, then screenshot nothing).
- Browser settings pages: no full `browser_snapshot` (or screenshot) of a SaaS settings, admin or integration page. Project, API-key, webhook and client-security pages often show tokens in plain text fields (a Sentry project page showed its Security Token). Use `browser_find` for the control you need, or a `browser_run_code_unsafe` that returns only states or booleans (`isChecked()`, a value comparison), never field values.
- Logs: `journalctl -u nginx`, access logs and debug logs hold URL tokens; filter with `grep -v 'token='` or `cut -d'?' -f1`, and never print a whole log.
- OpenWrt Wi-Fi: `uci show wireless`, `uci export wireless`, `/etc/config/wireless` and `ubus call network.wireless status` hold every Wi-Fi passphrase. Selecting lines by radio or network name does not help, because the key lines carry the same names (2026-12-25: this printed the passphrases of all networks on an access point). Query one radio or option (`uci show wireless.radio1`, `uci get wireless.radio1.channel`), use `iwinfo`, or drop the key lines first: `uci show wireless | grep -vE '\.(key[0-9]?|sae_password)='`.
- Agent history: never search or dump conversation-history files such as `~/.config/codex/history.jsonl` as part of source or configuration searches. They contain raw prompts and may include credentials and private identifiers. If a specific conversation is needed, inspect only that entry and redact sensitive fields before returning any output.

## Filtering what reaches the provider (`claude-ogl`, `codex-ogl`)

Hooks cannot stop a secret that is already in a prompt. `claude-ogl` and `codex-ogl` run the agent behind og-local, a local proxy with an ML detector that swaps PII and secrets for placeholders before the request leaves the machine and restores them in the reply. Plain `claude` and `codex` are unaffected.

- Coverage (tested with made-up values): it catches bare passwords, YAML passwords, webhook IDs, signed URLs, GitHub tokens and personal data. It **misses** AWS keys, JWTs, private-key blocks and age keys, so the hooks and the command rules above still matter for those.
- Secretgate (regex layer, `pkgs.secretgate`) catches exactly those formats but is **off by default**: chained behind og-local, any turn that calls a tool hangs (audit mode too, HTTP/1.1 does not help). Each tool alone works. Enable with `OGL_SECRETGATE_MODE=redact|audit|block` only to test a fix.
- Cost: og-local runs the detector on the CPU, so even a one-word reply takes about 35-50 s and a few minutes of CPU. Do not run it in bulk (for example `claude mcp list` starts every MCP server at once and spiked fnuc's load).
- `codex-ogl` rebuilds Codex's home from the real one, because `ogl codex` otherwise starts Codex with a bare config; it uses `--profile ogl` because current Codex rejects ogl's legacy `profile` key.
- HTTP MCP proxies trust `SSL_CERT_FILE`, so they keep working behind a TLS-intercepting proxy.

## Hooks

`agent-secret-guard` enforces the Bash cases and `agent-secret-scan` warns about credentials in tool results. If a command is blocked, use the suggested safe form; do not work around the hook.

## If it leaks anyway

Load the `leaked-credentials` skill now. When it asks for a prevention fix, add the missing command or habit to the list above.
