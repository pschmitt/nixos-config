# scan-mail: scan the sheets in the ScanSnap feeder (with scan-pdf) and mail
# the PDF from SCAN_MAIL_FROM. With SCAN_REMOTE set, the whole job runs on
# that SSH host: it has the mail account.
#
# default.nix joins lib.sh and this file into one script, which
# writeShellApplication checks in full; alone, variables shared across the
# two look unassigned or unused.
# shellcheck disable=SC2034,SC2154

usage() {
  local fd="$1"
  colors_for "$fd"
  cat >&"$fd" <<EOF
${bold}Usage:${reset} scan-mail [${cyan}OPTIONS${reset}] ADDRESS

Scan the sheets in the feeder into one PDF (blank pages dropped, OCR, pages
turned upright) and mail it to ADDRESS.

${bold}Options:${reset}
$(scan_options_help ocr)
  ${cyan}-k${reset}, ${cyan}--keep${reset} DIR         also save the PDF in DIR
  ${cyan}-h${reset}, ${cyan}--help${reset}             this help

${dim}Set NO_COLOR to turn the colors off.${reset}
EOF
}

main() {
  colors_for 2
  local to opt work pdf pages keep="" ssh_args=()
  declare -gA long_opts=([keep]="k:" [help]=h)
  add_scan_long_opts ocr
  if ! expand_long_opts "$@"
  then
    usage 2
    return 2
  fi
  set -- "${args[@]}"

  while getopts ":k:hDcr:BO" opt
  do
    if scan_option "$opt" "${OPTARG:-}"
    then
      continue
    fi
    case "$opt" in
      k) keep="$OPTARG" ;;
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
  if [[ "$#" -ne 1 || "$1" != ?*@?* ]]
  then
    err "give one mail address"
    usage 2
    return 2
  fi
  to="$1"
  check_scan_options || return 2
  set_scan_flags

  if [[ -n "$SCAN_REMOTE" ]]
  then
    info "Scanning and mailing through ${bold}${SCAN_REMOTE}${reset} (the host next to the scanner)"
    # A terminal there: its colors, and Ctrl+C reaches the scan.
    if [[ -t 0 && -t 1 ]]
    then
      ssh_args=(-t)
    fi
    # shellcheck disable=SC2029  # expanded here on purpose
    exec ssh "${ssh_args[@]}" "$SCAN_REMOTE" "$(remote_command scan-mail "${scan_flags[@]}" ${keep:+-k "$keep"} "$to")"
  fi

  work="$(mktemp -d)"
  # shellcheck disable=SC2064  # $work is fixed from here on
  trap "rm -rf '${work}'" EXIT
  pdf="${work}/scan-$(date +%Y-%m-%d_%H-%M-%S).pdf"
  scan-pdf "${scan_flags[@]}" -o "$pdf" || return 1
  pages="$(pdf_pages "$pdf")"
  if [[ -n "$keep" ]]
  then
    keep_copy "$pdf" "$keep"
  fi

  local mail_args=(--to "$to" --from "$SCAN_MAIL_FROM" --account "$SCAN_MAIL_ACCOUNT"
    --pages "${pages:-0}")
  if [[ "$ocr" -eq 1 ]]
  then
    mail_args+=(--ocr)
  fi
  scan-send-mail "${mail_args[@]}" "$pdf" || return 1
  ok "Mailed ${pdf##*/} to ${bold}${to}${reset}"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
