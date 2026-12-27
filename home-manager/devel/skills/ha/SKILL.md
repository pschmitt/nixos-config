---
name: ha
description: Use when working with the Home Assistant configuration for the `hv` VM, especially for YAML config changes, `config.d/` edits, MCP-backed inspection or control, hass-cli inspection, API calls, Lovelace dashboard editing (`.storage/lovelace.*`), and validation before or after changes. Read `AGENTS.md` in the repo before editing.
---

# Home Assistant

Use this skill for Home Assistant configuration and inspection work on the `hv` VM.

## Hermes Agent

Hermes has no `zhj`, no local HA tokens and may have no `/mnt/ha`. Use the `home-assistant`
MCP server for live control and read `references/hermes.md` for the file-edit fallback order.

## Repository

The HA config repo is mounted at `/mnt/ha` (SSHFS). Read `AGENTS.md` there and the linked topic guides for access details, working conventions, and Lovelace editing procedures.

## Lovelace / Dashboard Editing

Dashboards in storage mode live at `/mnt/ha/.storage/lovelace.<url-slug>` (underscores, e.g. `lovelace.main_dashboard`).

**Writing the file on disk does NOT update HA's in-memory cache.** After any manual `.storage/` edit, push it live with `just push-dashboard <url-slug>` (run in `/mnt/ha`).

- **Mi-casa** (`lovelace.mi_casa`) is generated — edit `dashboards/casa/build.py` and run `just build-casa`, never edit the storage file directly.
- **Other dashboards** — parse with `json`, mutate, write back, then `just push-dashboard <url-slug>`. See `/mnt/ha/docs/dashboards.md`.
- For raw API or `hass-cli` access use the dedicated AI Agent user: rbw entry `Home Assistant (AI Agent)`, field `Long-Lived Access Token` (see the `rbw` skill for using it without printing it; details in `/mnt/ha/docs/operations.md`). Don't use `zhj hass::secrets-gu5a`, which is the user's personal token.

## Never print credential stores

`.storage/core.config_entries`, `.storage/auth` and `secrets.yaml` hold
passwords, OAuth and API tokens; a single `rg`/`grep -A` over them has leaked
dozens of credentials. Claude Code blocks such commands. Instead:

- Inspect config entries with `zsh -lc 'zhj hass::config-entries [--domain X]'`:
  it lists domain, title, entry id and the key names of data/options, without
  values.
- Search `/mnt/ha` with `rg -l` (file names) and `--glob '!.storage/**' --glob
  '!secrets.yaml'`; read the file you found, never the store.
- For content searches, target one allowed file at a time. A broad `rg -n` across
  multiple YAML files or directories can be blocked by the secret guard even
  when `.storage` and `secrets.yaml` are excluded. Find candidate files with
  `rg -l`, then search the specific file (for example, `automations.yaml`).
- To change a value in a store, edit it in place with `jq`/`sed -i`, print
  nothing, and reload the domain.
- Validate with `zsh -lc 'zhj hass::check-config'`, not `ha core check` (which
  expands the resolved config, including `!secret` values). Read `ha core logs`
  through `grep` on a pattern, and `ha apps info` through `jq` on named fields.
- `ha_get_app(slug=...)` returns the app's options unmasked, `password`-format
  fields (API keys, sharing keys, broker passwords) included. Use
  `ha_get_app(source="installed")` for state and version, and read a single
  option through `ha_manage_app` proxy or a `python_transform` that drops
  secrets. On 2026-12-04 a slug lookup put an AIS-catcher sharing key into
  the transcript.
- `ha_get_integration` with `domain=` or `entry_id=` always returns the entry's
  options, `include_options=False` or not, and can leave secrets unmasked
  (OpenThings `devices[].secret`). For key names use `zhj hass::config-entries
  --domain X`; for the load state, `GET /api/config/config_entries/entry`
  filtered through `jq` to `domain`, `title`, `state` and `reason`. On
  2026-12-27 a domain lookup put two sleep mat secrets into the transcript.

## Repairs and stale warnings

For "I see a repair/warning for X", read `references/repairs.md` (how to list repairs, reload an integration, known recurring cases).

## MCP

When an MCP client is available, prefer the configured `home-assistant` MCP server (ha-mcp) for live entity state, tool-driven inspection, and control. Its connection URL is a secret; do not print it or log it. The `zhj hass-cli` and raw API fallbacks are for local Codex/shell workflows only.
