# Passkeys in automated browsers

The remote browsers have no security key and no platform authenticator.
`browser_passkey` arms your browser instead: for a few minutes (`minutes`,
default 5, at most 30; `0` stops) every passkey request of its pages on the
allowed sites is signed from the vault by the node's secret agent
(`rbw passkey assert`) and answered in the page. Nothing secret reaches you.

1. Open the sign-in page.
2. Call `browser_passkey` (with `site=` when you know it, e.g.
   `microsoft.com`). Its tool description lists the sites open to agents.
3. Click the site's passkey sign-in, or continue the flow that asks for it.
   Requests on page load and across origins (Microsoft's
   `login.microsoft.com/common/bridge/fido`) are answered too.
4. Take a snapshot to check that the site accepted the sign-in: a signed
   assertion does not prove that.

When it does not work:

- **The request started before you armed it:** a passkey request that is
  already pending is not answered by a later `browser_passkey`. Some flows
  start it without a passkey button: Google's account chooser jumps straight to
  `/challenge/pk` ("Verifying it's you…") when you pick the account, also in a
  "Sign in with Google" popup. Arm before that click. If the page already
  waits, start the step again (back to the account chooser) after arming.
- **Check that the vault has the passkey before you try:** look up the account
  with the rbw MCP's `search` (`url=https://accounts.google.com`). An entry per
  account (`google.com (<account>)`) does not mean every account has one; on
  2026-12-18 the account the Claude login used had none, and the sign-in had
  to go to the user.
- **The vault is locked:** the secret agent asks the user's phone first;
  the page waits up to five minutes.
- **The site is not allowed:** the tool says so. Hand the sign-in to the user
  ([human-handoff.md](human-handoff.md)).
- **No passkey, or several:** the page falls back to the browser's own prompt,
  which a remote browser cannot answer. Ask the user.
- **Firefox sessions:** not supported; use a Chromium session.

Autofill (conditional) passkey requests are left to the browser.

## Registering a passkey (`browser_passkey_create`)

A site's "Create a passkey" (`navigator.credentials.create()`) falls through to
the browser's own prompt, which a remote browser cannot answer.
`browser_passkey_create` arms the browser for one registration: the node's
secret agent runs `rbw passkey create`, which stores the new passkey in the
vault login you name and answers the page. Needs rbw 2.53 or later on the
secret agent's host.

1. Sign in to the site and get to its passkey settings (Google:
   myaccount.google.com, Passkeys, "Create a passkey").
2. Call `browser_passkey_create entry="<rbw entry name or id>" site=<site>`
   (e.g. `site=google.com`). Both are required: the entry is never picked for
   you. Check with the user which login receives it if it is not obvious.
   `minutes` defaults to 5; `replace=true` swaps an existing passkey of that
   entry for the site (without it, rbw refuses); `repeat=true` keeps it armed
   for more than one registration.
3. Click "Create a passkey" (and continue the site's prompts).
4. Call `browser_passkey_create status=true`: it reports entry, site and a
   short hash of the credential id, or the reason it failed. Nothing secret.
   The arm lapses after the first success.
5. Take a snapshot to check that the site accepted it, then prove it later
   with `browser_passkey` on a fresh sign-in.

A registration the site cannot get from rbw fails with the reason in the page
(and in `status`): rbw only makes ES256 platform passkeys, so a site that
requires a security key or no ES256 is refused. A person's registration in the
live view is answered from the vault too (below), so you need not arm it.

## Counters and clone warnings

Every assertion advances the passkey's counter in the vault. A Bitwarden
client that signs in to the same site with the same passkey and an older
counter may be rejected as a clone. This happened with Authelia
(`auth.brkn.lol`), which is why it is not open to agents. See
[counters.md](counters.md) before you change a counter or repair a site.

## Passkeys in the live view (a human signing in)

When a person signs in through the live view (`browser_ask_human`), a passkey
request they start there gets a prompt in the view: it shows whether rbw is
locked and which vault entry would sign in, with a picker when several match.
Approving has the secret agent sign it. A request that did not follow input
in the view within 15 s goes to the page's normal path, so an armed
`browser_passkey` keeps working while a person watches.

### A person creating a passkey in the live view

A "Create a passkey" the person starts in the view (input within the last
15 s) opens a prompt with the site, the request's user name, the vault's logins
for the site and a search of the whole vault. They pick the login that receives
the passkey, or "Save to a new login" (named after the site, with the request's
user name and origin as its address; no password), and the secret agent runs
`rbw passkey create`. A login that already has a passkey for the site is
replaced only after a second, explicit click. If rbw is locked the prompt offers
to unlock it from the phone. Cancel fails the page's `create()` with
`NotAllowedError`; "Another authenticator" leaves it to the browser. In a shared
browser (the extension) the browser's own dialog handles registrations. Needs
rbw 2.53+ (`--new`). When asking a person to register a passkey with
`browser_ask_human`, tell them to pick the entry in that prompt.
