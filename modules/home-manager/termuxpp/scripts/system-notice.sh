usage() {
  printf 'Usage: %s\n' "$(basename "$0")"
  printf 'Show a notification when this phone runs a Nix system older than %s days and CI published a newer one.\n' "$MAX_AGE_DAYS"
}

NOTIFICATION_ID=termuxpp-system-notice
MAX_AGE_DAYS=5
# A dismissed notice comes back after this many days, not every day.
REPEAT_DAYS=3

remove_notice() {
  rm -f -- "$1"
  timeout 15 tpp notification remove "$NOTIFICATION_ID" </dev/null >/dev/null 2>&1 || :
}

main() {
  local shown current installed published now days
  case "${1:-}" in
    '') ;;
    --help|-h)
      usage
      return 0
      ;;
    *)
      usage >&2
      return 2
      ;;
  esac

  shown="${XDG_STATE_HOME:-$HOME/.local/state}/termuxpp-system-notice"
  mkdir -p -- "$(dirname "$shown")"
  now=$(date +%s)
  current=$(nixpp generations | jq -er 'map(select(.current)) | first')
  installed=$(date -d "$(jq -er .date <<< "$current")" +%s)
  days=$(((now - installed) / 86400))
  if (( days < MAX_AGE_DAYS ))
  then
    remove_notice "$shown"
    printf 'The system is %s days old.\n' "$days"
    return 0
  fi

  # Reads the signed pin of the published system, a few kilobytes.
  published=$(nixpp upgrade --dry-run --json 2>/dev/null | jq -er .path)
  if [[ "$(basename "$published")" == "$(jq -er .generation <<< "$current")" ]]
  then
    remove_notice "$shown"
    printf 'The system is %s days old and still the newest one.\n' "$days"
    return 0
  fi
  if [[ -f "$shown" ]] && (( now - $(date -r "$shown" +%s) < REPEAT_DAYS * 86400 - 3600 ))
  then
    printf 'A newer system exists. The notice was shown already.\n'
    return 0
  fi

  # Nothing starts by itself: the button opens a session that shows the upgrade.
  timeout 15 tpp notification send --id "$NOTIFICATION_ID" \
    --title 'Nix system is out of date' \
    --content "Installed $days days ago, and a newer one is ready. It can be a large download." \
    --action-context guest \
    --button1 'Upgrade now' \
    --button1-action 'tpp session new --name nix-upgrade -- nixpp upgrade' \
    </dev/null
  touch -- "$shown"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
