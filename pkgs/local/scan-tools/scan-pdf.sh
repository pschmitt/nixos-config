# scan-pdf: scan the sheets in the ScanSnap feeder into one PDF. The only
# command that talks to the scanner: scan-copy and scan-mail use it. With
# SCAN_REMOTE set, the scan runs on that SSH host (the one next to the
# scanner) and the PDF comes back.
#
# default.nix joins lib.sh and this file into one script, which
# writeShellApplication checks in full; alone, variables shared across the
# two look unassigned or unused.
# shellcheck disable=SC2034,SC2154

usage() {
  local fd="$1"
  colors_for "$fd"
  cat >&"$fd" <<EOF
${bold}Usage:${reset} scan-pdf [${cyan}OPTIONS${reset}]

Scan the sheets in the feeder into one PDF: blank pages dropped, a text layer
(OCR), pages deskewed and turned upright.

${bold}Options:${reset}
  ${cyan}-o${reset}, ${cyan}--output${reset} FILE      where to write it (${cyan}-${reset}: stdout; default:
                            scan-YYYY-MM-DD_HH-MM-SS.pdf here)
$(scan_options_help ocr)
  ${cyan}-h${reset}, ${cyan}--help${reset}             this help

${dim}Set NO_COLOR to turn the colors off.${reset}
EOF
}

main() {
  colors_for 2
  local output="" opt
  declare -gA long_opts=([output]="o:" [help]=h)
  add_scan_long_opts ocr
  if ! expand_long_opts "$@"
  then
    usage 2
    return 2
  fi
  set -- "${args[@]}"

  while getopts ":o:hDcr:BO" opt
  do
    if scan_option "$opt" "${OPTARG:-}"
    then
      continue
    fi
    case "$opt" in
      o) output="$OPTARG" ;;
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
  check_scan_options || return 2
  if [[ -z "$output" ]]
  then
    output="scan-$(date +%Y-%m-%d_%H-%M-%S).pdf"
  fi

  if [[ -n "$SCAN_REMOTE" ]]
  then
    scan_remote "$output"
  else
    scan_here "$output"
  fi
}

# Another host talks to the scanner: the scan runs there and the PDF is its
# stdout (no terminal there: it would mangle the PDF).
scan_remote() {
  local output="$1" cmd part
  set_scan_flags
  cmd="$(remote_command scan-pdf "${scan_flags[@]}" -o -)"
  if [[ -t 2 && -z "${NO_COLOR:-}" ]]
  then
    cmd="CLICOLOR_FORCE=1 ${cmd}"
  fi
  info "Scanning through ${bold}${SCAN_REMOTE}${reset} (the host next to the scanner)"
  if [[ "$output" == - ]]
  then
    # shellcheck disable=SC2029  # expanded here on purpose
    exec ssh "$SCAN_REMOTE" "$cmd"
  fi
  part="${output}.part"
  # shellcheck disable=SC2029  # expanded here on purpose
  if ssh "$SCAN_REMOTE" "$cmd" > "$part" && [[ -s "$part" ]]
  then
    mv -f "$part" "$output"
    ok "Wrote ${bold}${output}${reset}"
    return 0
  fi
  rm -f "$part"
  err "the scan on ${SCAN_REMOTE} failed"
  return 1
}

work=""
listener_stopped=0
cleanup() {
  if [[ -n "$work" ]]
  then
    rm -rf "$work"
  fi
  if [[ "$listener_stopped" -eq 1 ]]
  then
    systemctl --user start scan-listen.service || true
  fi
}

scan_here() {
  local output="$1" deadline
  load_password || return 1

  if ! resolve_scanner
  then
    err "cannot resolve the scanner: ${SCAN_SCANNER}"
    return 1
  fi
  # The scanner sleeps and joins the Wi-Fi a little after it is switched on.
  if ! scanner_up
  then
    warn "Waiting for the scanner (switch it on, open the lid) ..."
    deadline=$((SECONDS + SCAN_WAIT))
    until scanner_up
    do
      if [[ "$SECONDS" -ge "$deadline" ]]
      then
        # ping may be unavailable here: let the scan itself say if it is down.
        warn "No answer from ${ip}, trying anyway"
        break
      fi
      sleep 2
    done
  fi

  work="$(mktemp -d)"
  trap cleanup EXIT
  # The scanner serves one connection at a time: the Scan-button listener
  # (the scan-listen user service) steps aside for this scan.
  if systemctl --user is-active --quiet scan-listen.service 2> /dev/null
  then
    info "Pausing scan-listen.service for this scan"
    systemctl --user stop scan-listen.service
    listener_stopped=1
  fi

  set_scan_args "$work"
  info "Scanning on ${bold}${SCAN_SCANNER}${reset} ($([[ "$duplex" -eq 1 ]] && echo duplex || echo front only), ${mode}, ${dpi} dpi) ..."
  scansnap ix500 --ip "$ip" scan "${scan_args[@]}" || return 1
  load_pages "$work" || return 1

  if [[ "$output" == - ]]
  then
    write_pdf "$work" "${work}/scan.pdf" || return 1
    ok "Scanned ${#pages[@]} page(s)"
    # Last, after every message.
    cat "${work}/scan.pdf"
  else
    write_pdf "$work" "$output" || return 1
    ok "Wrote ${bold}${output}${reset} (${#pages[@]} page(s))"
  fi
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
