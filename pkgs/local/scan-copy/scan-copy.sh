# scan-copy — put paper in the ScanSnap feeder, run it, get copies from the
# printer. Scanner host, printer queue and the Wi-Fi password file come from
# SCAN_COPY_SCANNER, SCAN_COPY_PRINTER and SCAN_COPY_PASSWORD_FILE.

# Colors for the stream given as $1, only on a terminal (and not with NO_COLOR).
colors_for() {
  if [[ -t "$1" && -z "${NO_COLOR:-}" ]]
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
                      (scan-YYYY-MM-DD_HH.MM.SS.pdf unless ${cyan}-o${reset} names it)

Blank pages are dropped, and PDFs get a text layer (OCR, deskewed and rotated
upright).

${bold}Options:${reset}
  ${cyan}-n${reset}, ${cyan}--copies${reset} COUNT     copies of every page (default: 1)
  ${cyan}-o${reset}, ${cyan}--output${reset} FILE      write a PDF instead of printing
  ${cyan}-m${reset}, ${cyan}--mail${reset} ADDRESS     mail the PDF to ADDRESS instead of printing
      ${cyan}--duplex${reset}           scan both sides of the sheets (default)
  ${cyan}-D${reset}, ${cyan}--no-duplex${reset}        scan the front of every sheet only
  ${cyan}-c${reset}, ${cyan}--color${reset}            color scan (default: grayscale)
  ${cyan}-r${reset}, ${cyan}--dpi${reset} DPI          resolution: 150, 200, 300 or 600 (default: 300)
  ${cyan}-B${reset}, ${cyan}--keep-blank${reset}       keep blank pages
  ${cyan}-O${reset}, ${cyan}--no-ocr${reset}           no OCR: a plain PDF, much faster
  ${cyan}-s${reset}, ${cyan}--scan-only${reset}        scan only, do not print (implies ${cyan}--keep${reset})
  ${cyan}-k${reset}, ${cyan}--keep${reset}             keep the scanned pages and say where they are
  ${cyan}-h${reset}, ${cyan}--help${reset}             this help

${dim}Set NO_COLOR to turn the colors off.${reset}
EOF
}

colors_for 2

copies=1
duplex=1
mode=gray
dpi=300
print=1
keep=0
pdf_out=""
mail_to=""
drop_blank=1
ocr=1

# Invoked as scan-pdf (a symlink to this script): write a PDF, do not print.
if [[ "${0##*/}" == "scan-pdf" ]]
then
  print=0
  pdf_out="scan-$(date +%Y-%m-%d_%H.%M.%S).pdf"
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

while getopts ":n:o:m:Dcr:BOskh" opt
do
  case "$opt" in
    n) copies="$OPTARG" ;;
    o) pdf_out="$OPTARG"; print=0 ;;
    m) mail_to="$OPTARG"; print=0 ;;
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

if [[ ! "$copies" =~ ^[1-9][0-9]*$ ]]
then
  err "invalid number of copies: ${copies}"
  exit 2
fi

if [[ ! -r "$SCAN_COPY_PASSWORD_FILE" ]]
then
  err "cannot read the scanner password file: ${SCAN_COPY_PASSWORD_FILE}"
  exit 1
fi

# The scanner is addressed by IP: broadcast discovery is unreliable.
ip="$(getent ahostsv4 "$SCAN_COPY_SCANNER" | awk 'NR == 1 { print $1 }')"
if [[ -z "$ip" ]]
then
  err "cannot resolve the scanner: ${SCAN_COPY_SCANNER}"
  exit 1
fi

# The scanner sleeps and joins the Wi-Fi a little after it is switched on.
if ! ping -c 1 -W 2 "$ip" > /dev/null 2>&1
then
  warn "Waiting for the scanner (switch it on, open the lid) ..."
  deadline=$((SECONDS + SCAN_COPY_WAIT))
  until ping -c 1 -W 2 "$ip" > /dev/null 2>&1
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

out="$(mktemp -d)"
cleanup() {
  if [[ "$keep" -eq 0 ]]
  then
    rm -rf "$out"
  fi
}
trap cleanup EXIT

# Mailing needs a PDF; keep it in the temporary directory unless -o names one.
if [[ -n "$mail_to" && -z "$pdf_out" ]]
then
  pdf_out="${out}/scan-$(date +%Y-%m-%d_%H.%M.%S).pdf"
fi

scan_args=(scan --mode "$mode" --dpi "$dpi" --page a4 --out "$out")
if [[ "$duplex" -eq 0 ]]
then
  scan_args+=(--simplex)
fi

# Not on the command line: it would show up in the process list.
SCANSNAP_PASSWORD="$(< "$SCAN_COPY_PASSWORD_FILE")"
export SCANSNAP_PASSWORD

info "Scanning on ${bold}${SCAN_COPY_SCANNER}${reset} ($([[ "$duplex" -eq 1 ]] && echo duplex || echo front only), ${mode}, ${dpi} dpi) ..."
scansnap ix500 --ip "$ip" "${scan_args[@]}"

# Every scan lands in a timestamped directory: one JPEG per page side.
mapfile -t pages < <(find "$out" -type f -name '*.jpg' | sort)
if [[ "${#pages[@]}" -eq 0 ]]
then
  err "nothing was scanned"
  exit 1
fi

if [[ "$drop_blank" -eq 1 ]]
then
  scanned="${#pages[@]}"
  mapfile -t pages < <(scan-drop-blank "${pages[@]}")
  if [[ "${#pages[@]}" -ne "$scanned" ]]
  then
    info "Dropped $((scanned - ${#pages[@]})) blank page(s)"
  fi
  if [[ "${#pages[@]}" -eq 0 ]]
  then
    err "every page was blank (use --keep-blank to keep them)"
    exit 1
  fi
fi

if [[ -n "$pdf_out" ]]
then
  # Lossless: the scanner's JPEGs go into the PDF as they are.
  if [[ "$ocr" -eq 1 ]]
  then
    img2pdf --pagesize A4 --output "${out}/plain.pdf" "${pages[@]}"
    info "Running OCR (${SCAN_COPY_OCR_LANGUAGES}) ..."
    ocrmypdf --quiet --rotate-pages --deskew --output-type pdf \
      -l "$SCAN_COPY_OCR_LANGUAGES" "${out}/plain.pdf" "$pdf_out"
  else
    img2pdf --pagesize A4 --output "$pdf_out" "${pages[@]}"
  fi
  ok "Wrote ${bold}${pdf_out}${reset} (${#pages[@]} page(s))"
fi

if [[ -n "$mail_to" ]]
then
  scan-send-mail --to "$mail_to" --from "$SCAN_COPY_MAIL_FROM" \
    --account "$SCAN_COPY_MAIL_ACCOUNT" --pages "${#pages[@]}" "$pdf_out"
  ok "Mailed ${pdf_out##*/} to ${bold}${mail_to}${reset}"
fi

if [[ "$print" -eq 1 ]]
then
  info "Printing ${#pages[@]} page(s) x ${copies} on ${bold}${SCAN_COPY_PRINTER}${reset} ..."
  lp -d "$SCAN_COPY_PRINTER" -n "$copies" -o fit-to-page -o media=A4 "${pages[@]}"
fi

if [[ "$keep" -eq 1 ]]
then
  info "Pages kept in ${out}"
fi
