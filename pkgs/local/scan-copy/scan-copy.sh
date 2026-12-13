# scan-copy — put paper in the ScanSnap feeder, run it, get copies from the
# printer. Scanner host, printer queue and the Wi-Fi password file come from
# SCAN_COPY_SCANNER, SCAN_COPY_PRINTER and SCAN_COPY_PASSWORD_FILE. With
# SCAN_COPY_REMOTE set, the scan runs on that SSH host (the one next to the
# scanner) and a PDF comes back.

# Colors for the stream given as $1, only on a terminal (and not with NO_COLOR).
# CLICOLOR_FORCE keeps them when another scan-copy relays this one over SSH.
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
err() { printf '%s\n' "${red}${bold}scan-copy:${reset} ${red}$*${reset}" >&2; }

usage() {
  local fd="$1"
  colors_for "$fd"
  cat >&"$fd" <<EOF
${bold}Usage:${reset}
  scan-copy [${cyan}OPTIONS${reset}]   scan the sheets in the feeder and print them
  scan-pdf  [${cyan}OPTIONS${reset}]   scan them into one PDF in the current directory
                      (scan-YYYY-MM-DD_HH-MM-SS.pdf unless ${cyan}-o${reset} names it)
  scan-listen [${cyan}OPTIONS${reset}] wait for the Scan button on the scanner: every press
                      becomes one PDF in the inbox (~/Documents/Incoming/local)

Blank pages are dropped, and PDFs get a text layer (OCR, deskewed and rotated
upright).

${bold}Options:${reset}
  ${cyan}-n${reset}, ${cyan}--copies${reset} COUNT     copies of every page (default: 1)
  ${cyan}-1${reset}, ${cyan}--one-sided${reset}        print on one side of the paper (default: both sides)
  ${cyan}-o${reset}, ${cyan}--output${reset} FILE      write a PDF instead of printing (${cyan}-${reset}: to stdout)
  ${cyan}-m${reset}, ${cyan}--mail${reset} ADDRESS     mail the PDF to ADDRESS instead of printing
      ${cyan}--duplex${reset}           scan both sides of the sheets (default)
  ${cyan}-D${reset}, ${cyan}--no-duplex${reset}        scan the front of every sheet only
  ${cyan}-c${reset}, ${cyan}--color${reset}            color scan (default: grayscale)
  ${cyan}-r${reset}, ${cyan}--dpi${reset} DPI          resolution: 150, 200, 300 or 600 (default: 300)
  ${cyan}-B${reset}, ${cyan}--keep-blank${reset}       keep blank pages
  ${cyan}-O${reset}, ${cyan}--no-ocr${reset}           no OCR: a plain PDF, much faster
  ${cyan}-s${reset}, ${cyan}--scan-only${reset}        scan only, do not print (implies ${cyan}--keep${reset})
  ${cyan}-k${reset}, ${cyan}--keep${reset}             keep the scanned pages and say where they are
  ${cyan}-l${reset}, ${cyan}--listen${reset}           wait for the scanner's Scan button (same as scan-listen)
  ${cyan}-i${reset}, ${cyan}--inbox${reset} DIR        where --listen writes the PDFs
                            (default: \$SCAN_COPY_INBOX or ~/Documents/Incoming/local)
  ${cyan}-h${reset}, ${cyan}--help${reset}             this help

${dim}Set NO_COLOR to turn the colors off.${reset}
EOF
}

colors_for 2

copies=1
sides=two-sided-long-edge
duplex=1
mode=gray
dpi=300
print=1
keep=0
pdf_out=""
mail_to=""
drop_blank=1
ocr=1
listen=0
inbox="${SCAN_COPY_INBOX:-$HOME/Documents/Incoming/local}"

# Invoked as scan-pdf (a symlink to this script): write a PDF, do not print.
if [[ "${0##*/}" == "scan-pdf" ]]
then
  print=0
  pdf_out="scan-$(date +%Y-%m-%d_%H-%M-%S).pdf"
elif [[ "${0##*/}" == "scan-listen" ]]
then
  print=0
  listen=1
fi

# Long options become their short twins, so getopts handles both (and bundles
# like -Dc). --name=value and --name value both work.
args=()
while [[ $# -gt 0 ]]
do
  case "$1" in
    --)
      shift
      args+=(-- "$@")
      break
      ;;
    --copies | --copies=*) short=n; takes_value=1 ;;
    --output | --output=*) short=o; takes_value=1 ;;
    --mail | --mail=*) short=m; takes_value=1 ;;
    --dpi | --dpi=*) short=r; takes_value=1 ;;
    --inbox | --inbox=*) short=i; takes_value=1 ;;
    --listen) short=l; takes_value=0 ;;
    --one-sided) short=1; takes_value=0 ;;
    --duplex) short=""; takes_value=0 ;;
    --no-duplex) short=D; takes_value=0 ;;
    --color) short=c; takes_value=0 ;;
    --keep-blank) short=B; takes_value=0 ;;
    --no-ocr) short=O; takes_value=0 ;;
    --scan-only) short=s; takes_value=0 ;;
    --keep) short=k; takes_value=0 ;;
    --help) short=h; takes_value=0 ;;
    --*)
      err "unknown option: ${1%%=*}"
      usage 2
      exit 2
      ;;
    *)
      args+=("$1")
      shift
      continue
      ;;
  esac

  opt_arg="$1"
  shift
  if [[ "$takes_value" -eq 1 ]]
  then
    if [[ "$opt_arg" == *=* ]]
    then
      args+=("-${short}" "${opt_arg#*=}")
    elif [[ $# -gt 0 ]]
    then
      args+=("-${short}" "$1")
      shift
    else
      err "option ${opt_arg} needs a value"
      usage 2
      exit 2
    fi
  elif [[ -n "$short" ]]
  then
    args+=("-${short}")
  fi
done
set -- "${args[@]}"

while getopts ":n:o:m:i:l1Dcr:BOskh" opt
do
  case "$opt" in
    n) copies="$OPTARG" ;;
    o) pdf_out="$OPTARG"; print=0 ;;
    m) mail_to="$OPTARG"; print=0 ;;
    i) inbox="$OPTARG" ;;
    l) listen=1; print=0 ;;
    1) sides=one-sided ;;
    D) duplex=0 ;;
    c) mode=color ;;
    r) dpi="$OPTARG" ;;
    B) drop_blank=0 ;;
    O) ocr=0 ;;
    s) print=0; keep=1 ;;
    k) keep=1 ;;
    h) usage 1; exit 0 ;;
    :)
      err "option -${OPTARG} needs a value"
      usage 2
      exit 2
      ;;
    *)
      err "unknown option: -${OPTARG}"
      usage 2
      exit 2
      ;;
  esac
done

if [[ "$listen" -eq 1 && "$SCAN_COPY_LISTENER" != 1 ]]
then
  err "the Scan-button listener is not enabled on this host (the scanner serves one connection: services.scansnap.listener.enable picks the host)"
  exit 2
fi

if [[ "$listen" -eq 1 && -n "$mail_to" ]]
then
  err "--listen cannot be combined with --mail"
  exit 2
fi

if [[ ! "$copies" =~ ^[1-9][0-9]*$ ]]
then
  err "invalid number of copies: ${copies}"
  exit 2
fi

# Another host talks to the scanner: run the scan there. A PDF comes back over
# SSH (stdout); printing, mailing and kept pages happen on that host.
if [[ -n "$SCAN_COPY_REMOTE" ]]
then
  remote_args=(scan-copy -n "$copies" -r "$dpi")
  if [[ "$sides" == one-sided ]]
  then
    remote_args+=(-1)
  fi
  if [[ "$duplex" -eq 0 ]]
  then
    remote_args+=(-D)
  fi
  if [[ "$mode" == color ]]
  then
    remote_args+=(-c)
  fi
  if [[ "$drop_blank" -eq 0 ]]
  then
    remote_args+=(-B)
  fi
  if [[ "$ocr" -eq 0 ]]
  then
    remote_args+=(-O)
  fi
  if [[ -n "$mail_to" ]]
  then
    remote_args+=(-m "$mail_to")
  fi
  if [[ -n "$pdf_out" ]]
  then
    remote_args+=(-o -)
  elif [[ "$print" -eq 0 && -z "$mail_to" ]]
  then
    remote_args+=(-s)
  elif [[ "$keep" -eq 1 ]]
  then
    remote_args+=(-k)
  fi
  if [[ "$keep" -eq 1 ]]
  then
    warn "Scanned pages are kept on ${SCAN_COPY_REMOTE}, not here"
  fi

  info "Scanning through ${bold}${SCAN_COPY_REMOTE}${reset} (the host next to the scanner)"
  # Quoted here on purpose: the remote shell runs it as one command line.
  remote_cmd="$(printf '%q ' "${remote_args[@]}")"

  if [[ -z "$pdf_out" ]]
  then
    # A terminal on the remote side: its colors, and Ctrl+C reaches the scan.
    ssh_args=()
    if [[ -t 0 && -t 1 ]]
    then
      ssh_args=(-t)
    fi
    # shellcheck disable=SC2029
    exec ssh "${ssh_args[@]}" "$SCAN_COPY_REMOTE" "$remote_cmd"
  fi

  # The PDF is the remote stdout: no terminal there (it would mangle it).
  if [[ -t 2 && -z "${NO_COLOR:-}" ]]
  then
    remote_cmd="CLICOLOR_FORCE=1 ${remote_cmd}"
  fi
  if [[ "$pdf_out" == - ]]
  then
    # shellcheck disable=SC2029
    exec ssh "$SCAN_COPY_REMOTE" "$remote_cmd"
  fi
  part="${pdf_out}.part"
  # shellcheck disable=SC2029
  if ssh "$SCAN_COPY_REMOTE" "$remote_cmd" > "$part" && [[ -s "$part" ]]
  then
    mv -f "$part" "$pdf_out"
    ok "Wrote ${bold}${pdf_out}${reset}"
    exit 0
  fi
  rm -f "$part"
  err "the scan on ${SCAN_COPY_REMOTE} failed"
  exit 1
fi

# -o -: the PDF goes to stdout (how a remote scan-copy gets it back).
to_stdout=0
if [[ "$pdf_out" == - ]]
then
  if [[ "$listen" -eq 1 ]]
  then
    err "--listen cannot write to stdout"
    exit 2
  fi
  to_stdout=1
  pdf_out=""
fi

if [[ ! -r "$SCAN_COPY_PASSWORD_FILE" ]]
then
  err "cannot read the scanner password file: ${SCAN_COPY_PASSWORD_FILE}"
  exit 1
fi

# The scanner is addressed by IP: broadcast discovery is unreliable.
resolve_scanner() {
  ip="$(getent ahostsv4 "$SCAN_COPY_SCANNER" | awk 'NR == 1 { print $1 }')"
  [[ -n "$ip" ]]
}

scanner_up() {
  resolve_scanner && ping -c 1 -W 2 "$ip" > /dev/null 2>&1
}

# The listener waits for the scanner as long as it takes (it is often off).
if [[ "$listen" -eq 0 ]]
then
  if ! resolve_scanner
  then
    err "cannot resolve the scanner: ${SCAN_COPY_SCANNER}"
    exit 1
  fi

  # The scanner sleeps and joins the Wi-Fi a little after it is switched on.
  if ! scanner_up
  then
    warn "Waiting for the scanner (switch it on, open the lid) ..."
    deadline=$((SECONDS + SCAN_COPY_WAIT))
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
fi

out="$(mktemp -d)"
listener_stopped=0
cleanup() {
  if [[ "$keep" -eq 0 ]]
  then
    rm -rf "$out"
  fi
  if [[ "$listener_stopped" -eq 1 ]]
  then
    systemctl --user start scan-listen.service || true
  fi
}
trap cleanup EXIT

# The scanner serves one connection at a time: a background listener (the
# scan-listen user service) steps aside for a normal scan.
if [[ "$listen" -eq 0 ]] && systemctl --user is-active --quiet scan-listen.service 2> /dev/null
then
  info "Pausing scan-listen.service for this scan"
  systemctl --user stop scan-listen.service
  listener_stopped=1
fi

# Mailing and stdout need a PDF; keep it in the temporary directory unless -o
# names one.
if [[ ( -n "$mail_to" || "$to_stdout" -eq 1 ) && -z "$pdf_out" ]]
then
  pdf_out="${out}/scan-$(date +%Y-%m-%d_%H-%M-%S).pdf"
fi

scan_args=(--mode "$mode" --dpi "$dpi" --page a4 --out "$out")
if [[ "$duplex" -eq 0 ]]
then
  scan_args+=(--simplex)
fi

# Not on the command line: it would show up in the process list.
SCANSNAP_PASSWORD="$(< "$SCAN_COPY_PASSWORD_FILE")"
export SCANSNAP_PASSWORD

# load_pages DIR: pages = the scanned JPEGs of DIR, minus the blank ones.
# Every scan lands in a timestamped directory: one JPEG per page side.
load_pages() {
  mapfile -t pages < <(find "$1" -type f -name '*.jpg' | sort)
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

# write_pdf FILE: the pages as one PDF, with a text layer unless --no-ocr. The
# file appears whole (a sync client must not pick up a half-written one).
write_pdf() {
  local result plain
  result="$(mktemp "${out}/result-XXXXXX.pdf")"
  # Lossless: the scanner's JPEGs go into the PDF as they are.
  if [[ "$ocr" -eq 1 ]]
  then
    plain="$(mktemp "${out}/plain-XXXXXX.pdf")"
    img2pdf --pagesize A4 --output "$plain" "${pages[@]}" || return 1
    info "Running OCR (${SCAN_COPY_OCR_LANGUAGES}) ..."
    # Upside-down text pages score about 14 in tesseract's orientation
    # check, right at ocrmypdf's default threshold (14), and were left
    # upside down; pages too faint or text-poor to judge score below 1.
    ocrmypdf --quiet --rotate-pages --rotate-pages-threshold 5 --deskew \
      --output-type pdf \
      -l "$SCAN_COPY_OCR_LANGUAGES" "$plain" "$result" || return 1
    rm -f "$plain"
  else
    img2pdf --pagesize A4 --output "$result" "${pages[@]}" || return 1
  fi
  # mktemp makes it 0600; a sync client copies that mode, and Nextcloud (another
  # user) could then not read the file. Same mode as a new file of the umask.
  chmod "$(printf '%o' $((0666 & ~$(umask))))" "$result"
  mv -f "$result" "$1"
}

# listen_session: scan on every press of the Scan button until the scanner
# goes away (switched off, out of Wi-Fi) or the connection fails.
listen_session() {
  local line dir pdf in_traceback=0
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
      if load_pages "$dir" && write_pdf "$pdf"
      then
        ok "Wrote ${bold}${pdf}${reset} (${#pages[@]} page(s))"
      else
        warn "Scan skipped, waiting for the next press"
      fi
      if [[ "$keep" -eq 0 ]]
      then
        rm -rf "$dir"
      fi
    elif [[ "$line" == "Reconnecting failed:"* ]]
    then
      kill "${LISTEN_PID:-}" 2> /dev/null || true
      break
    fi
  done
  wait "${LISTEN_PID:-}" 2> /dev/null || true
}

if [[ "$listen" -eq 1 ]]
then
  mkdir -p "$inbox"
  info "Listening for the Scan button: PDFs go to ${bold}${inbox}${reset} (Ctrl+C quits)"
  while true
  do
    if ! scanner_up
    then
      warn "Scanner ${SCAN_COPY_SCANNER} is off or out of reach, waiting for it ..."
      until scanner_up
      do
        sleep 10
      done
    fi
    info "Scanner ${bold}${SCAN_COPY_SCANNER}${reset} is up, press ${bold}Scan${reset} on it"
    started=$SECONDS
    listen_session || true
    warn "Lost the scanner, waiting for it again"
    # A session that fails right away (still booting, wrong password) must not spin.
    if [[ $((SECONDS - started)) -lt 30 ]]
    then
      sleep 30
    else
      sleep 5
    fi
  done
fi

info "Scanning on ${bold}${SCAN_COPY_SCANNER}${reset} ($([[ "$duplex" -eq 1 ]] && echo duplex || echo front only), ${mode}, ${dpi} dpi) ..."
scansnap ix500 --ip "$ip" scan "${scan_args[@]}"

load_pages "$out" || exit 1

if [[ -n "$pdf_out" ]]
then
  write_pdf "$pdf_out" || exit 1
  if [[ "$to_stdout" -eq 1 ]]
  then
    ok "Scanned ${#pages[@]} page(s)"
  else
    ok "Wrote ${bold}${pdf_out}${reset} (${#pages[@]} page(s))"
  fi
fi

if [[ -n "$mail_to" ]]
then
  mail_args=(--to "$mail_to" --from "$SCAN_COPY_MAIL_FROM"
    --account "$SCAN_COPY_MAIL_ACCOUNT" --pages "${#pages[@]}")
  if [[ "$ocr" -eq 1 ]]
  then
    mail_args+=(--ocr)
  fi
  scan-send-mail "${mail_args[@]}" "$pdf_out"
  ok "Mailed ${pdf_out##*/} to ${bold}${mail_to}${reset}"
fi

if [[ "$print" -eq 1 ]]
then
  info "Printing ${#pages[@]} page(s) x ${copies} on ${bold}${SCAN_COPY_PRINTER}${reset} (${sides}) ..."
  # One document, so the pages pair up front and back (CUPS starts every
  # document of a job on a new sheet). Collated: every copy is a whole set.
  print_pdf="$(mktemp "${out}/print-XXXXXX.pdf")"
  img2pdf --pagesize A4 --output "$print_pdf" "${pages[@]}"
  lp -d "$SCAN_COPY_PRINTER" -n "$copies" -o collate=true -o sides="$sides" \
    -o fit-to-page -o media=A4 "$print_pdf"
fi

if [[ "$keep" -eq 1 ]]
then
  info "Pages kept in ${out}"
fi

# Last, after every message: the PDF on stdout.
if [[ "$to_stdout" -eq 1 ]]
then
  cat "$pdf_out"
fi
