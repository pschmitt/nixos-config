#!/usr/bin/env bash
# PreToolUse hook (Bash; Claude Code and Codex): refuse commands that routinely dump credentials into the
# transcript. Every pattern below caused a row in the leaked-credentials note.
# Exit 2 + stderr blocks the call and tells the agent what to do instead.

command="$(jq -r '.tool_input.command // empty' 2>/dev/null || true)"
[[ -n "$command" ]] || exit 0

deny() {
  echo "Blocked (credentials would land in the transcript): $1" >&2
  exit 2
}

# Regexes live in variables: bash cannot parse a bare ( or | inside [[ =~ ]].
start='(^|[[:space:];|&(])'
readers='(cat|bat|less|more|head|tail|rg|grep|egrep|sed|awk|jq|yq|python3?|nl|strings|xxd)'
re_ha_store='(core\.config_entries|core\.restore_state|\.storage/auth|secrets\.ya?ml|frigate\.yaml\.bak)'
re_reader="${start}${readers}([[:space:]]|$)"
re_search="${start}(rg|grep|egrep)[[:space:]]"
re_mnt_ha='/mnt/ha(/\.storage)?([[:space:]]|$)'
re_ps="${start}ps[[:space:]]+(-?[a-zA-Z]*(aux|ef|axww|eww|auxww)|.*-o[[:space:]]*[a-z,]*(args|command|cmd))"
re_pgrep="${start}pgrep[[:space:]]+-[a-zA-Z]*[af][a-zA-Z]*([[:space:]]|$)"
re_proc='/proc/[^[:space:]]*/(cmdline|environ)'
re_envnames='(env|printenv)[[:space:]]*\|[[:space:]]*(cut|wc)[[:space:]]'
re_env='(^|[;&|(])[[:space:]]*(env|printenv|export|declare[[:space:]]+-x|set)[[:space:]]*([|;&]|$)'
re_rbw='rbw[[:space:]].*(--json|--raw)'
re_jqpipe='\|[[:space:]]*(jq|python3?)[[:space:]]'
re_redirect='>[[:space:]]*[^[:space:]&]'
re_gitdiff="${start}git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?(diff|show|log[[:space:]]+([^|;&]*[[:space:]])?(-p|--patch|-u)([[:space:]]|\$)|stash[[:space:]]+show)"
# Repos whose .gitattributes route *.sops.yaml through the decrypting textconv driver.
re_sopspath='(sops|secrets|nixos-config-private|ansible-stuff|host_vars)'
re_osl='openstack[[:space:]].*(list|show)[[:space:]].*--long'
re_haapps="${start}ha[[:space:]]+(apps|addons)[[:space:]]+info"
re_hacheck="${start}ha[[:space:]]+core[[:space:]]+check"
re_ansible='(ansible-playbook|just[[:space:]]+(wrt|openwrt))[^|]*--diff'
re_trim='\|[[:space:]]*(tail|head|grep)'
# OpenCode's server returns resolved provider options (API keys) on these.
re_opencode='opencode[[:space:]].*/(api/)?(provider|config)([/?[:space:]"'"'"']|$)'
re_ocapi='(curl|wget|xh|http)[[:space:]].*/(api/provider|config/providers)([/?[:space:]"'"'"']|$)'
# Text filters over decrypted SOPS output keep multi-line values (private keys).
re_sopsfilter="${start}sops[[:space:]]+(-d|--decrypt|decrypt)[[:space:]][^|]*\\|[[:space:]]*(sed|grep|egrep|rg|awk|head|tail|cut|less|cat)([[:space:]]|$)"
# OpenWrt: whole-section output of the wireless config carries every Wi-Fi passphrase.
quote="[\"']"
re_uci='uci[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*'
re_uciwifi="${re_uci}(show|export|changes)([[:space:]]*(\$|[|;&)]|${quote})|[[:space:]]+${quote}?wireless)"
re_ucikey="(^|[[:space:];|&]|${quote})${re_uci}get[[:space:]]+${quote}?wireless\\.[^[:space:]]*\\.(key[0-9]?|sae_password)"
re_wififile="(${start}|${quote})${readers}[[:space:]][^|;&]*(/etc/config/wireless|/run/hostapd[^[:space:]]*\\.conf)"
re_wifistatus='(ubus[[:space:]].*network\.wireless[[:space:]]+status|(^|[^[:alnum:]_/-])wifi[[:space:]]+status)'
# Radio sections and these options never hold a passphrase.
re_ucisafe="${re_uci}show[[:space:]]+${quote}?wireless\\.(radio[0-9]+(\\.[a-z_]+)?|[^.[:space:]]+\\.(band|channel|country|device|disabled|encryption|hidden|htmode|ifname|isolate|mode|network|path|ssid|txpower|type))([^[:alnum:]_.]|\$)"
re_wififilter='\|[[:space:]]*((grep|egrep|rg)[[:space:]]+(-[a-zA-Z]*v|--invert-match)[^;&]*key|sed[[:space:]][^;&]*(s[/,#][^;&]*key|key[^;&]*/d)|(grep|egrep|rg)[[:space:]]+-[a-zA-Z]*[cq]|wc[[:space:]])'
# zsh MULTIOS: "cmd 2>&1 >/dev/null | x" pipes stdout too (it goes to both).
re_multios='2>&1[[:space:]]*1?>[[:space:]]*/dev/null[^|;&]*\|'

# Home Assistant stores: whole entry lines carry passwords, OAuth tokens, API keys.
if [[ "$command" =~ $re_ha_store ]] &&
  [[ "$command" =~ $re_reader ]] &&
  [[ "$command" != *hass::config-entries* ]] &&
  [[ ! "$command" =~ ${start}sed[[:space:]]+(-[a-zA-Z]*i|--in-place) ]] &&
  [[ ! "$command" =~ $re_redirect ]]
then
  deny "use 'zsh -lc \"zhj hass::config-entries [--domain X]\"' for config entries; never read secrets.yaml or .storage/auth. To edit one value, use sed -i/jq with an in-place write and print nothing."
fi

# Broad searches over /mnt/ha pull the same files in.
if [[ "$command" =~ $re_search ]] &&
  [[ "$command" =~ $re_mnt_ha ]] &&
  [[ "$command" != *--glob* && "$command" != *--exclude* && "$command" != *-l* && "$command" != *--files-with-matches* ]]
then
  deny "searching /mnt/ha or /mnt/ha/.storage prints credential-bearing lines. Use 'rg -l' (file names only), exclude .storage and secrets.yaml via --glob '!...', or hass::config-entries."
fi

# Process listings with arguments: signed browser-daemon URLs, ustreamer --passwd, tokens.
if [[ "$command" =~ $re_ps ]] ||
  [[ "$command" =~ $re_pgrep ]] ||
  [[ "$command" =~ $re_proc ]]
then
  deny "process listings print command lines (signed URLs, --passwd, tokens). Use 'pgrep -l NAME', 'pgrep -c NAME' or 'ps -o pid,etime,comm -p PID'."
fi

# Whole-environment dumps.
if [[ "$command" =~ $re_env && ! "$command" =~ $re_envnames ]]
then
  deny "dumping the environment prints SOPS_AGE_KEY and tokens. Print the single variable you need, or 'env | cut -d= -f1' for names only."
fi

# rbw returning whole entries (passwords, TOTP seeds, passkeys, recovery codes).
if [[ "$command" =~ $re_rbw ]] &&
  [[ ! "$command" =~ (--redact|--mask|--no-secrets|RBW_REDACT) ]] &&
  [[ ! "$command" =~ $re_jqpipe ]] &&
  [[ ! "$command" =~ $re_redirect ]]
then
  deny "rbw --json/--raw prints the whole entry. Add --redact (rbw --redact get --json NAME), use the rbw MCP, 'rbw get --field NAME' into a variable, or pipe straight into jq with an explicit field selection."
fi

# Diffs of SOPS files go through the textconv driver and print plaintext.
if [[ "$command" =~ $re_gitdiff ]] &&
  [[ "$command" != *--no-textconv* && "$command" != *--stat* && "$command" != *--name-only* && "$command" != *--name-status* && "$command" != *--numstat* && "$command" != *--shortstat* && "$command" != *--check* ]] &&
  [[ "$command" =~ $re_sopspath || "$PWD" == *nixos-config-private* || "$PWD" == *ansible-stuff* ]]
then
  deny "git diff/show on SOPS-backed paths decrypts via textconv. Add --no-textconv (or --stat/--name-only)."
fi

# Listing key names by filtering decrypted YAML prints block-scalar values too
# (2026-12-11: sed over two hosts' secrets printed their SSH host private keys).
if [[ "$command" =~ $re_sopsfilter ]]
then
  deny "text filters over 'sops decrypt' output print secret values (multi-line ones survive line filters). For key names use: sops decrypt --output-type json FILE | jq -r 'paths(scalars) | join(\"/\")'. For one value's check: sops decrypt --extract '[\"a\"][\"b\"]' FILE | sha256sum | cut -c1-8."
fi

# Verbose CLIs that echo credentials.
if [[ "$command" =~ $re_osl ]]
then
  deny "'openstack ... --long' prints server properties incl. admin_pass. Select columns with -c."
fi
if [[ "$command" =~ $re_haapps ]]
then
  deny "'ha apps info' prints add-on options (passwords, UUIDs). Pipe through jq selecting named fields."
fi
if [[ "$command" =~ $re_hacheck ]]
then
  deny "'ha core check' expands the resolved config. Use 'zsh -lc \"zhj hass::check-config\"'."
fi
if [[ "$command" =~ $re_opencode || "$command" =~ $re_ocapi ]]
then
  deny "OpenCode's /api/provider, /config and /config/providers return resolved provider options incl. API keys. For models use 'opencode models' or GET /api/model."
fi
if [[ "$command" =~ $re_ansible ]] && [[ ! "$command" =~ $re_trim ]]
then
  deny "ansible --diff prints rendered templates with credentials. Drop --diff or pipe through grep for task names only."
fi

# 2026-12-25: 'uci show wireless' behind a grep for the radio names printed all PSKs.
wifi_command="$(sed -E "s~${re_ucisafe}~ ; ~g" <<<"$command")"
if [[ "$wifi_command" =~ $re_uciwifi || "$command" =~ $re_ucikey || "$command" =~ $re_wififile || "$command" =~ $re_wifistatus ]] &&
  [[ ! "$command" =~ $re_wififilter ]]
then
  deny "OpenWrt's wireless config holds the Wi-Fi passphrases. Query one radio or option ('uci show wireless.radio1', 'uci get wireless.radio1.channel'), use 'iwinfo' for the live state, or drop the key lines first: uci show wireless | grep -vE '\\.(key[0-9]?|sae_password)='."
fi

if [[ "$command" =~ $re_multios ]]
then
  deny "in zsh, 'cmd 2>&1 >/dev/null | ...' does not discard stdout (MULTIOS sends it to the pipe too). Use 'cmd > /dev/null' and check the exit status, write stderr to a file ('2> FILE'), or run the line with 'bash -c'."
fi

exit 0
