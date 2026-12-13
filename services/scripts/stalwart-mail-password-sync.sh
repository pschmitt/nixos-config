# shellcheck shell=bash
# shellcheck disable=SC2154  # user_file, password_file, mail_host come from the wrapper
# Set Stalwart mail account passwords from a JSON object
# {"<address>": "<password>"} read on stdin. An account is changed only when
# an SMTP login with the given password fails, so a run with nothing to do
# changes nothing. Accounts themselves come from the provisioning plan; an
# address without an account is reported and skipped.
#
# Each wrong password costs one failed login from 127.0.0.1, which counts
# towards Stalwart's authentication ban rate.
#
# The wrapper sets user_file and password_file (the provisioning login) and
# mail_host (the name the submission listener's certificate is for).
#
#   stalwart-mail-password-sync [--dry-run] < passwords.json

dry_run=0
case "${1:-}" in
  --dry-run) dry_run=1 ;;
  "") ;;
  *)
    echo "usage: stalwart-mail-password-sync [--dry-run] < passwords.json" >&2
    exit 2
    ;;
esac

umask 077
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

cat > "$work/passwords.json"
if ! jq -e 'type == "object"' "$work/passwords.json" > /dev/null; then
  echo "stdin is not a JSON object of address to password" >&2
  exit 2
fi

export STALWART_URL="http://127.0.0.1:8080"
STALWART_USER="$(< "$user_file")"
STALWART_PASSWORD="$(< "$password_file")"
export STALWART_USER STALWART_PASSWORD

# "<name>@<domain>" -> account id, for user accounts only.
stalwart-cli query Domain --fields id,name --json | jq -s 'map({(.id): .name}) | add' \
  > "$work/domains.json"
stalwart-cli query Account --fields id,name,domainId,@type --json |
  jq -s --slurpfile d "$work/domains.json" '
    map(select(.["@type"] == "User") | {(.name + "@" + $d[0][.domainId]): .id}) | add
  ' > "$work/accounts.json"

# SMTP AUTH against the local submission listener. The login goes to curl in
# a config file, never on the command line. Prints "ok", "wrong" (the server
# refused the login: curl exit 67) or "error" (anything else, e.g. a dropped
# connection when Stalwart throttles many logins in a row; retried first).
smtp_login() {
  local address="$1" attempt rc
  jq -r --arg a "$address" '
    def q: gsub("\\\\"; "\\\\") | gsub("\""; "\\\"");
    "user = \"" + ($a | q) + ":" + (.[$a] | q) + "\""
  ' "$work/passwords.json" > "$work/curlrc"
  for attempt in 1 2 3 4 5; do
    rc=0
    curl --silent --max-time 20 \
      --url "smtp://${mail_host}:587" --resolve "${mail_host}:587:127.0.0.1" \
      --ssl-reqd --request NOOP --config "$work/curlrc" > /dev/null 2>&1 || rc=$?
    case "$rc" in
      0) echo ok; return ;;
      67) echo wrong; return ;;
    esac
    sleep $((attempt * 2))
  done
  echo error
}

failed=0
while IFS= read -r address; do
  id=$(jq -r --arg a "$address" '.[$a] // empty' "$work/accounts.json")
  if [[ -z $id ]]; then
    echo "skip    $address (no such account)"
    continue
  fi
  case "$(smtp_login "$address")" in
    ok)
      echo "ok      $address"
      continue
      ;;
    error)
      echo "ERROR   $address (no answer from the SMTP listener, left alone)"
      failed=1
      continue
      ;;
  esac
  if ((dry_run)); then
    echo "differs $address"
    continue
  fi
  jq --arg a "$address" '{"credentials/0/secret": .[$a]}' "$work/passwords.json" |
    stalwart-cli update Account "$id" --stdin > /dev/null
  if [[ "$(smtp_login "$address")" == ok ]]; then
    echo "set     $address"
  else
    echo "FAILED  $address (set, but the login still fails)"
    failed=1
  fi
done < <(jq -r 'keys[]' "$work/passwords.json")

exit "$failed"
