# scan-copy — put paper in the ScanSnap feeder, run it, get copies from the
# printer. Scanner host, printer queue and the Wi-Fi password file come from
# SCAN_COPY_SCANNER, SCAN_COPY_PRINTER and SCAN_COPY_PASSWORD_FILE.

usage() {
  cat <<EOF
Usage: scan-copy [-n COPIES] [-o FILE.pdf] [-m ADDRESS] [-S] [-c] [-r DPI] [-B] [-O] [-s] [-k]
       scan-pdf  [-o FILE.pdf] [-m ADDRESS] [-S] [-c] [-r DPI] [-B] [-O]

scan-copy prints what it scans; scan-pdf (same tool) writes one PDF into the
current directory instead: scan-YYYY-MM-DD_HH.MM.SS.pdf unless -o names it.
Blank pages are dropped, and PDFs get a text layer (OCR, deskewed and rotated
upright).

  -n COPIES  copies of every page (default: 1)
  -o FILE    write a PDF instead of printing
  -m ADDRESS mail the PDF to ADDRESS instead of printing
  -S         scan the front of every sheet only (default: both sides; blank backs are dropped)
  -d         accepted and ignored, both sides are the default
  -c         color scan (default: grayscale)
  -r DPI     scan resolution: 150, 200, 300 or 600 (default: 300)
  -B         keep blank pages
  -O         no OCR: a plain PDF, much faster
  -s         scan only, do not print (implies -k)
  -k         keep the scanned pages and say where they are
  -h         this help
EOF
}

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

while getopts "n:o:m:dScr:BOskh" opt
do
  case "$opt" in
    n) copies="$OPTARG" ;;
    o) pdf_out="$OPTARG"; print=0 ;;
    m) mail_to="$OPTARG"; print=0 ;;
    d) duplex=1 ;;
    S) duplex=0 ;;
    c) mode=color ;;
    r) dpi="$OPTARG" ;;
    B) drop_blank=0 ;;
    O) ocr=0 ;;
    s) print=0; keep=1 ;;
    k) keep=1 ;;
    h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

if [[ ! "$copies" =~ ^[1-9][0-9]*$ ]]
then
  echo "scan-copy: invalid number of copies: ${copies}" >&2
  exit 2
fi

if [[ ! -r "$SCAN_COPY_PASSWORD_FILE" ]]
then
  echo "scan-copy: cannot read the scanner password file: ${SCAN_COPY_PASSWORD_FILE}" >&2
  exit 1
fi

# The scanner is addressed by IP: broadcast discovery is unreliable.
ip="$(getent ahostsv4 "$SCAN_COPY_SCANNER" | awk 'NR == 1 { print $1 }')"
if [[ -z "$ip" ]]
then
  echo "scan-copy: cannot resolve the scanner: ${SCAN_COPY_SCANNER}" >&2
  exit 1
fi

# The scanner sleeps and joins the Wi-Fi a little after it is switched on.
if ! ping -c 1 -W 2 "$ip" > /dev/null 2>&1
then
  echo "Waiting for the scanner (switch it on, open the lid) ..." >&2
  deadline=$((SECONDS + SCAN_COPY_WAIT))
  until ping -c 1 -W 2 "$ip" > /dev/null 2>&1
  do
    if [[ "$SECONDS" -ge "$deadline" ]]
    then
      # ping may be unavailable here: let the scan itself say if it is down.
      echo "scan-copy: no answer from ${ip}, trying anyway" >&2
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

echo "Scanning on ${SCAN_COPY_SCANNER} ..." >&2
scansnap ix500 --ip "$ip" "${scan_args[@]}"

# Every scan lands in a timestamped directory: one JPEG per page side.
mapfile -t pages < <(find "$out" -type f -name '*.jpg' | sort)
if [[ "${#pages[@]}" -eq 0 ]]
then
  echo "scan-copy: nothing was scanned" >&2
  exit 1
fi

if [[ "$drop_blank" -eq 1 ]]
then
  scanned="${#pages[@]}"
  mapfile -t pages < <(scan-drop-blank "${pages[@]}")
  if [[ "${#pages[@]}" -ne "$scanned" ]]
  then
    echo "Dropped $((scanned - ${#pages[@]})) blank page(s)" >&2
  fi
  if [[ "${#pages[@]}" -eq 0 ]]
  then
    echo "scan-copy: every page was blank (use -B to keep them)" >&2
    exit 1
  fi
fi

if [[ -n "$pdf_out" ]]
then
  # Lossless: the scanner's JPEGs go into the PDF as they are.
  if [[ "$ocr" -eq 1 ]]
  then
    img2pdf --pagesize A4 --output "${out}/plain.pdf" "${pages[@]}"
    echo "Running OCR (${SCAN_COPY_OCR_LANGUAGES}) ..." >&2
    ocrmypdf --quiet --rotate-pages --deskew --output-type pdf \
      -l "$SCAN_COPY_OCR_LANGUAGES" "${out}/plain.pdf" "$pdf_out"
  else
    img2pdf --pagesize A4 --output "$pdf_out" "${pages[@]}"
  fi
  echo "Wrote ${pdf_out} (${#pages[@]} page(s))" >&2
fi

if [[ -n "$mail_to" ]]
then
  scan-send-mail --to "$mail_to" --from "$SCAN_COPY_MAIL_FROM" \
    --account "$SCAN_COPY_MAIL_ACCOUNT" --pages "${#pages[@]}" "$pdf_out"
  echo "Mailed ${pdf_out##*/} to ${mail_to}" >&2
fi

if [[ "$print" -eq 1 ]]
then
  echo "Printing ${#pages[@]} page(s) x ${copies} on ${SCAN_COPY_PRINTER} ..." >&2
  lp -d "$SCAN_COPY_PRINTER" -n "$copies" -o fit-to-page -o media=A4 "${pages[@]}"
fi

if [[ "$keep" -eq 1 ]]
then
  echo "Pages kept in ${out}" >&2
fi
