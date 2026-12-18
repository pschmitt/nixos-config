---
name: browser-login
description: >-
  Sign in to sites in automated browser sessions (the browser-daemon MCP)
  without exposing credentials: fill passwords, usernames and TOTP codes with
  browser_fill_secret, sign passkeys from the vault with browser_passkey, and
  hand a CAPTCHA, device approval or login to the user with browser_ask_human,
  and use a signed-in session's cookies or tokens elsewhere with browser_fetch
  and browser_export_auth, and take a secret a page shows into a file with
  browser_secret_to_file. Use whenever an automated browser task hits a login
  form, a passkey/WebAuthn/FIDO2 challenge, a CAPTCHA or a 2FA prompt, or a
  task needs a browser session's login for an API, curl or a CLI.
---

# Browser login

Use this skill when an automated browser session driven by the
`browser-daemon` MCP has to sign in. The MCP does the sensitive parts itself;
nothing secret ever goes through your tool calls.

## Choose the way in

- **Username, password or TOTP code:** `browser_fill_secret entry="<rbw
  entry>" field=username|password|totp target=<ref>` (`submit=true` presses
  Enter). It reads the value from rbw, only types it on a site the entry is
  saved for, and masks it in later results. Its tool description lists the
  entries allowed for agents.
- **Passkey (WebAuthn, FIDO2, "security key", "sign in with a passkey"):**
  call `browser_passkey` (optionally `site=`), then click the site's passkey
  sign-in as usual and take a snapshot. To register a new passkey into a vault
  login, use `browser_passkey_create entry=... site=...` before clicking the
  site's "Create a passkey". See
  [references/passkeys.md](references/passkeys.md).
- **Anything a person must do** (a CAPTCHA or other bot check, approving on
  another device, an entry not allowed for agents): `browser_ask_human
  message="<what to do>"` sends the user a link to the live view of your page.
  Then leave the page alone, wait (`browser_wait_for`) and take a snapshot.
  See [references/human-handoff.md](references/human-handoff.md).

If the vault is locked, the MCP or the node's secret agent asks the user to
unlock it on their phone; for shell work see the `rbw` skill.

## Rules for the MCP

Never type a password, token or TOTP code with `browser_type`, `browser_fill_form` or `browser_run_code_unsafe`: the `browser-daemon` MCP echoes every call into the transcript and its logs. Never run `rbw get` on an entry just to type it: without a password it prints the notes. For anything not allowed for agents, have the user type it in the live view (`browser_ask_human`).

## Use a browser login elsewhere

When a page is signed in and you need that login outside the browser (a
site's API, `curl`, a CLI), never read cookies or tokens with Playwright's
tools or `browser_shared_command`: their answers are logged. Instead:

- `browser_fetch url=... [method= headers= body=]` makes one request with the
  page's cookies for that address (and `bearer_storage_key=` for a token from
  its storage) and returns the answer with the values masked. Prefer this.
- `browser_export_auth [format=header|cookies|json]` writes the login to a
  private file in `$XDG_RUNTIME_DIR` that is deleted after `minutes` (default
  15). The default `header` file goes to `curl -H @FILE ...`; curl 8.22
  ignores the cookies of a jar file (`cookies`) it reads. Never `cat`, print
  or copy the file. The answer lists cookie names and the page's storage keys, so you
  can pick `storage_keys` (json) or `bearer_storage_key`.

Cookies and bearer/access tokens that authorize requests are credentials. An
OAuth access token may also authorize API calls, so treat it like an API token
or password. `storage_keys` are names only: pass the key name to
`bearer_storage_key` or `browser_export_auth`; never inspect or copy the value.
`browser_fetch` attaches a selected bearer token to that request, while
`browser_export_auth` writes auth material to its private temporary file. A
separately issued API token shown by a page is also a credential; use
`browser_secret_to_file` to save it without exposing it in the transcript.

Both work on your own page or on a shared browser's tab (`browser`, `tab`,
`daemon` from `browser_shared_nodes`, shared with control), on the sites their
tool description lists. An exported session cookie is the account: if one
ever shows up in output, it is a leaked credential.

## A secret a page shows

A console that shows a secret once (OAuth client secret, API key, recovery
code) must not reach the transcript: never read it with `browser_snapshot`,
`browser_evaluate`, a screenshot or `browser_run_code_unsafe` (no file access
there anyway). Use `browser_secret_to_file target=<ref or selector>
[regex=...] [expect_prefix=...]`: it writes the value to a private file in
`$XDG_RUNTIME_DIR` (deleted after `minutes`) and answers with the path, length
and a short hash only. Use the file by path from the shell (`"$(cat FILE)"`
into a secrets tool such as `sops set`), never print it. Only on the sites the
tool description lists (`--allow-export`).

A secret the site hands out as a **download** (a GitHub App private key
`.pem`, a recovery-codes file) never passes through a tool answer either. Click
the button, then save the file from the shell straight into a `0700`
directory: `browser-daemon session downloads SESSION` lists it (find SESSION
with `browser-daemon session list`), and `browser-daemon session download
SESSION ID -o DIR/FILE` saves it (with two downloads of the same name, pass
the newest ID). Ignore the path the MCP reports as "Downloaded file ... to":
that copy is empty. Check only its armor line and size, pipe it into the
secret store, and `shred -u` the file only after that succeeded (chained with
`&&`, not `;`), or a failed check destroys the only copy. Each click on such a button
makes a new key on the site, so if the download shows `canceled` (browser-daemon
before 0.23.12 cancelled every download a Playwright client started), delete
the orphaned key on the site before trying again.

## Rules

- Never type a secret with `browser_type`, `browser_fill_form` or
  `browser_run_code_unsafe`: every call is echoed into the transcript and
  logs. Never run `rbw get` just to type a value.
- Never solve or bypass a bot check yourself. **Google sign-in** shows a
  CAPTCHA to these browsers right after the email, before any passkey is
  offered. Decide early: hand the task to the user (a file to import, an API
  route) or ask them to solve it with `browser_ask_human`.
- A password field that shows its value, a "your password is ..." line, or a
  page that copies a secret elsewhere puts it into snapshots: stop and say so.
- Take no `browser_snapshot` or screenshot while a login form is open and you
  are about to click: a mistimed click on the show-password toggle, a
  prefilled field or a revealed API key lands in the transcript. Fill with
  `browser_fill_secret`, submit, and snapshot only after the page changed.
  Login, MFA and OAuth callback URLs carry tokens too: do not print them.
- If a secret or a passkey key ever ends up in a tool call, a log or your
  output, say so at once and follow the leaked-credentials rules (the passkey
  must be deleted on the site and registered again).
