#!/usr/bin/env bash
# Copy the recent Scan-button PDFs from the (closed) Documents folder into
# Hermes' scans inbox, and drop copies that are too old or whose scan is gone.
# Hermes itself cannot read Documents; this is all it gets of it.
#
# usage: hermes-scans-inbox SOURCE_DIR INBOX_DIR MAX_AGE_MINUTES

usage() {
  echo "usage: ${0##*/} SOURCE_DIR INBOX_DIR MAX_AGE_MINUTES"
}

main() {
  if [[ "$#" -ne 3 ]]
  then
    usage >&2
    return 2
  fi
  local src="$1" inbox="$2" max_minutes="$3"
  local f name copy tmp

  while IFS= read -r -d '' f
  do
    name="${f##*/}"
    copy="${inbox}/${name}"
    # Copies keep the scan's mtime, so only a changed scan is copied again.
    if [[ -e "$copy" && ! "$f" -nt "$copy" ]]
    then
      continue
    fi
    tmp=$(mktemp "${inbox}/.${name}.XXXXXX")
    if ! cp --no-dereference --preserve=timestamps "$f" "$tmp" || [[ -L "$tmp" ]]
    then
      rm -f -- "$tmp"
      continue
    fi
    chmod 0640 "$tmp"
    mv -fT -- "$tmp" "$copy"
  done < <(find "$src" -maxdepth 1 -type f -name 'scan-*.pdf' -mmin "-${max_minutes}" -print0)

  while IFS= read -r -d '' copy
  do
    name="${copy##*/}"
    if [[ ! -e "${src}/${name}" ]] || [[ -n "$(find "$copy" -mmin "+${max_minutes}")" ]]
    then
      rm -f "$copy"
    fi
  done < <(find "$inbox" -maxdepth 1 -type f -name 'scan-*.pdf' -print0)
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
