# scan-listen: wait for the Scan button on the ScanSnap; every press becomes
# one PDF in the inbox. For the one host that runs it (the scanner serves a
# single connection): the scan-listen user service, see services/scansnap.nix.
#
# default.nix joins lib.sh and this file into one script, which
# writeShellApplication checks in full; alone, variables shared across the
# two look unassigned or unused.
# shellcheck disable=SC2034,SC2154

usage() {
  local fd="$1"
  colors_for "$fd"
  cat >&"$fd" <<EOF
${bold}Usage:${reset} scan-listen [${cyan}OPTIONS${reset}]

Wait for the Scan button on the scanner: every press becomes one PDF
(scan-YYYY-MM-DD_HH-MM-SS.pdf, blank pages dropped, OCR, pages turned
upright) in the inbox. Runs until stopped; waits for the scanner when it is
off.

${bold}Options:${reset}
  ${cyan}-i${reset}, ${cyan}--inbox${reset} DIR        where the PDFs go
                            (default: \$SCAN_INBOX or ~/Documents/Incoming/local)
  ${cyan}-h${reset}, ${cyan}--help${reset}             this help

${dim}Set NO_COLOR to turn the colors off.${reset}
EOF
}

work=""
cleanup() {
  if [[ -n "$work" ]]
  then
    rm -rf "$work"
  fi
}

# listen_session INBOX: scan on every press of the Scan button until the
# scanner goes away (switched off, out of Wi-Fi) or the connection fails.
listen_session() {
  local inbox="$1" line dir pdf in_traceback=0
  # A coprocess, to be able to stop scansnap: it never gives up on its own
  # and reports every failed reconnect, forever.
  coproc LISTEN { exec scansnap ix500 --ip "$ip" listen "${scan_args[@]}" 2>&1; }
  # (bash unsets LISTEN as soon as the process is gone, hence the default)
  while [[ -n "${LISTEN[0]:-}" ]] && IFS= read -r line <&"${LISTEN[0]}"
  do
    # A Python traceback is noise here: keep its last line only.
    if [[ "$line" == "Traceback "* ]]
    then
      in_traceback=1
      continue
    elif [[ "$in_traceback" -eq 1 && "$line" == [[:space:]]* ]]
    then
      continue
    elif [[ "$in_traceback" -eq 1 ]]
    then
      in_traceback=0
      warn "Cannot talk to the scanner: ${line} (is another scansnap or ScanSnap Home connected?)"
      continue
    fi
    printf '%s\n' "$line" >&2
    if [[ "$line" == *" sheet(s) → "* ]]
    then
      dir="${line#*→ }"
      pdf="${inbox}/scan-$(date +%Y-%m-%d_%H-%M-%S).pdf"
      if load_pages "$dir" && write_pdf "$work" "$pdf"
      then
        ok "Wrote ${bold}${pdf}${reset} (${#pages[@]} page(s))"
      else
        warn "Scan skipped, waiting for the next press"
      fi
      rm -rf "$dir"
    elif [[ "$line" == "Reconnecting failed:"* ]]
    then
      kill "${LISTEN_PID:-}" 2> /dev/null || true
      break
    fi
  done
  wait "${LISTEN_PID:-}" 2> /dev/null || true
}

main() {
  colors_for 2
  local inbox="${SCAN_INBOX:-$HOME/Documents/Incoming/local}" opt started
  declare -gA long_opts=([inbox]="i:" [help]=h)
  if ! expand_long_opts "$@"
  then
    usage 2
    return 2
  fi
  set -- "${args[@]}"

  while getopts ":i:h" opt
  do
    case "$opt" in
      i) inbox="$OPTARG" ;;
      h)
        usage 1
        return 0
        ;;
      :)
        err "option -${OPTARG} needs a value"
        usage 2
        return 2
        ;;
      *)
        err "unknown option: -${OPTARG}"
        usage 2
        return 2
        ;;
    esac
  done
  shift $((OPTIND - 1))
  if [[ "$#" -gt 0 ]]
  then
    err "unexpected argument: $1"
    usage 2
    return 2
  fi

  load_password || return 1
  mkdir -p "$inbox"
  work="$(mktemp -d)"
  trap cleanup EXIT
  # The physical Scan button always starts in color.
  mode=color
  set_scan_args "$work"

  info "Listening for the Scan button: PDFs go to ${bold}${inbox}${reset} (Ctrl+C quits)"
  while true
  do
    if ! scanner_up
    then
      warn "Scanner ${SCAN_SCANNER} is off or out of reach, waiting for it ..."
      until scanner_up
      do
        sleep 10
      done
    fi
    info "Scanner ${bold}${SCAN_SCANNER}${reset} is up, press ${bold}Scan${reset} on it"
    started=$SECONDS
    listen_session "$inbox" || true
    warn "Lost the scanner, waiting for it again"
    # A session that fails right away (still booting, wrong password) must not spin.
    if [[ $((SECONDS - started)) -lt 30 ]]
    then
      sleep 30
    else
      sleep 5
    fi
  done
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
