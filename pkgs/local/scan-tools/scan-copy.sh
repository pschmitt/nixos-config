# scan-copy: the photocopier. Scan the sheets in the ScanSnap feeder (with
# scan-pdf, here or on SCAN_REMOTE) and print them on SCAN_PRINTER. Nothing
# else: scan-pdf writes PDFs, scan-mail mails them.
#
# default.nix joins lib.sh and this file into one script, which
# writeShellApplication checks in full; alone, variables shared across the
# two look unassigned or unused.
# shellcheck disable=SC2034,SC2154

usage() {
  local fd="$1"
  colors_for "$fd"
  cat >&"$fd" <<EOF
${bold}Usage:${reset} scan-copy [${cyan}OPTIONS${reset}]

Copy the sheets in the feeder: scan them and print them on ${SCAN_PRINTER}.
Blank pages are dropped; the copy is printed on both sides of the paper.

${bold}Options:${reset}
  ${cyan}-n${reset}, ${cyan}--copies${reset} COUNT     copies of every page (default: 1)
  ${cyan}-1${reset}, ${cyan}--one-sided${reset}        print on one side of the paper (default: both sides)
$(scan_options_help)
  ${cyan}-k${reset}, ${cyan}--keep${reset} DIR         also save the PDF in DIR
  ${cyan}-h${reset}, ${cyan}--help${reset}             this help

${dim}Set NO_COLOR to turn the colors off.${reset}
EOF
}

main() {
  colors_for 2
  local copies=1 sides=two-sided-long-edge opt work pdf pages keep=""
  declare -gA long_opts=([copies]="n:" [one-sided]=1 [keep]="k:" [help]=h)
  add_scan_long_opts
  if ! expand_long_opts "$@"
  then
    usage 2
    return 2
  fi
  set -- "${args[@]}"

  while getopts ":n:1k:hDcr:B" opt
  do
    if scan_option "$opt" "${OPTARG:-}"
    then
      continue
    fi
    case "$opt" in
      n) copies="$OPTARG" ;;
      1) sides=one-sided ;;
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
  if [[ "$#" -gt 0 ]]
  then
    err "unexpected argument: $1"
    usage 2
    return 2
  fi
  if [[ ! "$copies" =~ ^[1-9][0-9]*$ ]]
  then
    err "invalid number of copies: ${copies}"
    return 2
  fi
  check_scan_options || return 2

  work="$(mktemp -d)"
  # shellcheck disable=SC2064  # $work is fixed from here on
  trap "rm -rf '${work}'" EXIT
  pdf="${work}/scan.pdf"
  # A copy needs no text layer: the plain scan prints the same, much sooner.
  ocr=0
  set_scan_flags
  scan-pdf "${scan_flags[@]}" -o "$pdf" || return 1
  pages="$(pdf_pages "$pdf")"
  if [[ -n "$keep" ]]
  then
    keep_copy "$pdf" "$keep"
  fi

  info "Printing ${pages:-the} page(s) x ${copies} on ${bold}${SCAN_PRINTER}${reset} (${sides}) ..."
  # One document, so the pages pair up front and back (CUPS starts every
  # document of a job on a new sheet). Collated: every copy is a whole set.
  lp -d "$SCAN_PRINTER" -n "$copies" -o collate=true -o sides="$sides" \
    -o fit-to-page -o media=A4 "$pdf" > /dev/null || return 1
  ok "Sent to ${bold}${SCAN_PRINTER}${reset}"
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
