# Shared by scan-pdf, scan-copy, scan-mail and scan-listen: default.nix puts
# it in front of each command. Settings come from SCAN_* (see default.nix).
#
# default.nix joins lib.sh and this file into one script, which
# writeShellApplication checks in full; alone, variables shared across the
# two look unassigned or unused.
# shellcheck disable=SC2034,SC2154

prog="${0##*/}"

# Colors for the stream given as $1, only on a terminal (and not with NO_COLOR).
# CLICOLOR_FORCE keeps them when a command on another host relays this one.
colors_for() {
  if [[ ( -t "$1" || -n "${CLICOLOR_FORCE:-}" ) && -z "${NO_COLOR:-}" ]]
  then
    bold=$'\e[1m'
    dim=$'\e[2m'
    red=$'\e[31m'
    green=$'\e[32m'
    yellow=$'\e[33m'
    cyan=$'\e[36m'
    reset=$'\e[0m'
  else
    bold="" dim="" red="" green="" yellow="" cyan="" reset=""
  fi
}

info() { printf '%s\n' "${cyan}==>${reset} $*" >&2; }
ok() { printf '%s\n' "${green}✔${reset} $*" >&2; }
warn() { printf '%s\n' "${yellow}!${reset} $*" >&2; }
err() { printf '%s\n' "${red}${bold}${prog}:${reset} ${red}$*${reset}" >&2; }

# expand_long_opts ARGS...: long options become their short twins in the
# global array `args`, so getopts handles both (and bundles like -Dc).
# long_opts (an associative array the command declares) maps a long name to
# its short letter, with a trailing ':' when it takes a value; an empty
# letter accepts the option and does nothing (a default spelled out).
expand_long_opts() {
  local name spec short
  args=()
  while [[ "$#" -gt 0 ]]
  do
    case "$1" in
      --)
        args+=("$@")
        return 0
        ;;
      --*)
        name="${1#--}"
        name="${name%%=*}"
        if [[ -z "${long_opts[$name]+set}" ]]
        then
          err "unknown option: --${name}"
          return 2
        fi
        spec="${long_opts[$name]}"
        short="${spec%:}"
        if [[ "$spec" == *: ]]
        then
          if [[ "$1" == *=* ]]
          then
            args+=("-${short}" "${1#*=}")
            shift
          elif [[ "$#" -gt 1 ]]
          then
            args+=("-${short}" "$2")
            shift 2
          else
            err "option --${name} needs a value"
            return 2
          fi
        else
          if [[ "$1" == *=* ]]
          then
            err "option --${name} takes no value"
            return 2
          fi
          if [[ -n "$short" ]]
          then
            args+=("-${short}")
          fi
          shift
        fi
        ;;
      *)
        args+=("$1")
        shift
        ;;
    esac
  done
}

# Scan settings of every command that scans: the options, their help, and
# the flags that pass them on to scan-pdf (here or on SCAN_REMOTE).
duplex=1
mode=gray
dpi=300
drop_blank=1
ocr=1

# add_scan_long_opts [ocr]: the scan options' long names (--no-ocr only
# with "ocr": a copy is never OCRed).
add_scan_long_opts() {
  long_opts[duplex]=""
  long_opts[no-duplex]=D
  long_opts[color]=c
  long_opts[dpi]="r:"
  long_opts[keep-blank]=B
  if [[ "${1:-}" == ocr ]]
  then
    long_opts[no-ocr]=O
  fi
}

# scan_option OPT ARG: apply one getopts result; false if not a scan option.
scan_option() {
  case "$1" in
    D) duplex=0 ;;
    c) mode=color ;;
    r) dpi="$2" ;;
    B) drop_blank=0 ;;
    O) ocr=0 ;;
    *) return 1 ;;
  esac
}

check_scan_options() {
  case "$dpi" in
    150 | 200 | 300 | 600) ;;
    *)
      err "invalid resolution: ${dpi} (150, 200, 300 or 600)"
      return 2
      ;;
  esac
}

# scan_options_help [ocr]
scan_options_help() {
  cat <<EOF
      ${cyan}--duplex${reset}           scan both sides of the sheets (default)
  ${cyan}-D${reset}, ${cyan}--no-duplex${reset}        scan the front of every sheet only
  ${cyan}-c${reset}, ${cyan}--color${reset}            color scan (default: grayscale)
  ${cyan}-r${reset}, ${cyan}--dpi${reset} DPI          resolution: 150, 200, 300 or 600 (default: 300)
  ${cyan}-B${reset}, ${cyan}--keep-blank${reset}       keep blank pages
EOF
  if [[ "${1:-}" == ocr ]]
  then
    cat <<EOF
  ${cyan}-O${reset}, ${cyan}--no-ocr${reset}           no OCR: a plain PDF, much faster
EOF
  fi
}

# Sets the global array `scan_flags`: the scan settings as scan-pdf options.
set_scan_flags() {
  scan_flags=(-r "$dpi")
  if [[ "$duplex" -eq 0 ]]
  then
    scan_flags+=(-D)
  fi
  if [[ "$mode" == color ]]
  then
    scan_flags+=(-c)
  fi
  if [[ "$drop_blank" -eq 0 ]]
  then
    scan_flags+=(-B)
  fi
  if [[ "$ocr" -eq 0 ]]
  then
    scan_flags+=(-O)
  fi
}

# remote_command CMD ARGS...: one shell-quoted command line for SCAN_REMOTE
# (its login shell runs it as one string).
remote_command() {
  printf '%q ' "$@"
}

# --- The scanner itself (scan-pdf and scan-listen) ---

# The scanner is addressed by IP: broadcast discovery is unreliable.
resolve_scanner() {
  ip="$(getent ahostsv4 "$SCAN_SCANNER" | awk 'NR == 1 { print $1 }')"
  [[ -n "$ip" ]]
}

scanner_up() {
  resolve_scanner && ping -c 1 -W 2 "$ip" > /dev/null 2>&1
}

# Not on the command line: it would show up in the process list.
load_password() {
  if [[ ! -r "$SCAN_PASSWORD_FILE" ]]
  then
    err "cannot read the scanner password file: ${SCAN_PASSWORD_FILE}"
    return 1
  fi
  SCANSNAP_PASSWORD="$(< "$SCAN_PASSWORD_FILE")"
  export SCANSNAP_PASSWORD
}

# Sets the global array `scan_args`: scansnap's options for the settings,
# writing into DIR.
set_scan_args() {
  scan_args=(--mode "$mode" --dpi "$dpi" --page a4 --out "$1")
  if [[ "$duplex" -eq 0 ]]
  then
    scan_args+=(--simplex)
  fi
}

# load_pages DIR: the global array `pages` = the scanned JPEGs of DIR, minus
# the blank ones. Every scan lands in a timestamped directory: one JPEG per
# page side.
load_pages() {
  # scansnap names the sides pageNNN_front/back.jpg. A plain sort puts
  # "back" before "front"; sort by sheet number, then front before back.
  mapfile -t pages < <(
    find "$1" -type f -name '*.jpg' -printf '%f\t%p\n' |
      LC_ALL=C sort -t _ -k1,1V -k2,2r |
      cut -f2-
  )
  if [[ "${#pages[@]}" -eq 0 ]]
  then
    err "nothing was scanned"
    return 1
  fi

  if [[ "$drop_blank" -eq 1 ]]
  then
    local scanned="${#pages[@]}"
    mapfile -t pages < <(scan-drop-blank "${pages[@]}")
    if [[ "${#pages[@]}" -ne "$scanned" ]]
    then
      info "Dropped $((scanned - ${#pages[@]})) blank page(s)"
    fi
    if [[ "${#pages[@]}" -eq 0 ]]
    then
      err "every page was blank (use --keep-blank to keep them)"
      return 1
    fi
  fi
}

# write_pdf WORKDIR FILE: the pages as one PDF, with a text layer unless
# --no-ocr. The file appears whole (a sync client must not pick up a
# half-written one).
write_pdf() {
  local work="$1" target="$2" result plain
  result="$(mktemp "${work}/result-XXXXXX.pdf")"
  # Lossless: the scanner's JPEGs go into the PDF as they are.
  if [[ "$ocr" -eq 1 ]]
  then
    plain="$(mktemp "${work}/plain-XXXXXX.pdf")"
    # This feeder's raw sides are upside down. Start upright even on pages
    # too sparse for OCR orientation detection; OCR can still correct a
    # confidently detected page that was inserted the other way around.
    img2pdf --rotation 180 --pagesize A4 --output "$plain" "${pages[@]}" || return 1
    info "Running OCR (${SCAN_OCR_LANGUAGES}) ..."
    # Upside-down text pages score about 14 in tesseract's orientation
    # check, right at ocrmypdf's default threshold (14), and were left
    # upside down; pages too faint or text-poor to judge score below 1.
    ocrmypdf --quiet --rotate-pages --rotate-pages-threshold 5 --deskew \
      --output-type pdf \
      -l "$SCAN_OCR_LANGUAGES" "$plain" "$result" || return 1
    rm -f "$plain"
  else
    img2pdf --rotation 180 --pagesize A4 --output "$result" "${pages[@]}" || return 1
  fi
  # mktemp makes it 0600; a sync client copies that mode, and Nextcloud (another
  # user) could then not read the file. Same mode as a new file of the umask.
  chmod "$(printf '%o' $((0666 & ~$(umask))))" "$result"
  mv -f "$result" "$target"
}

# keep_copy PDF DIR: also save the scan in DIR, under its date. A failure
# here only warns: the scan itself went through.
keep_copy() {
  local dest
  dest="${2}/scan-$(date +%Y-%m-%d_%H-%M-%S).pdf"
  if mkdir -p -- "$2" && cp -- "$1" "$dest"
  then
    info "Saved a copy as ${dest}"
  else
    warn "could not save a copy in $2"
  fi
}

# pdf_pages FILE: its page count.
pdf_pages() {
  pdfinfo "$1" 2> /dev/null | awk '/^Pages:/ { print $2 }'
}

# vim: set ft=sh et ts=2 sw=2 :
