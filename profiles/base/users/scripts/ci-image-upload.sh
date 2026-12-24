#!/usr/bin/env bash
# Forced command of the CI key (../github-actions.nix). It takes one request:
#   ssh HOST upload TARGET NAME.img.zst SHA256 < image
# The image lands in IMAGE_ROOT/TARGET, and only the newest KEEP_IMAGES stay.

set -euo pipefail

usage() {
  echo "Usage: upload TARGET NAME.img.zst SHA256 < image" >&2
}

main() {
  local root="${IMAGE_ROOT:?}" keep="${KEEP_IMAGES:?}" max_bytes="${MAX_BYTES:?}"
  # Anchored patterns without "/" and without a leading dot: a request cannot
  # leave the image directory.
  local request='^upload ([a-z0-9][a-z0-9-]{0,62}) ([A-Za-z0-9][A-Za-z0-9._+-]{0,200}\.img\.zst) ([0-9a-f]{64})$'

  if [[ ! "${SSH_ORIGINAL_COMMAND:-}" =~ $request ]]
  then
    usage
    return 2
  fi

  local dir="${root}/${BASH_REMATCH[1]}"
  local name="${BASH_REMATCH[2]}"
  local want="${BASH_REMATCH[3]}"

  # nginx reads the images as "other"; IMAGE_ROOT itself is closed to others.
  umask 022
  mkdir -p -- "$dir"

  # Not local: the EXIT trap runs after main returned.
  tmp="$(mktemp -- "${dir}/.upload.XXXXXXXX")"
  trap 'rm -f -- "$tmp"' EXIT

  # One byte over the limit is enough to fail the checksum.
  head -c "$((max_bytes + 1))" > "$tmp"

  local got
  got="$(sha256sum < "$tmp")"
  got="${got%% *}"
  if [[ "$got" != "$want" ]]
  then
    echo "Checksum mismatch: the upload is incomplete or larger than ${max_bytes} bytes" >&2
    return 1
  fi

  chmod 0644 -- "$tmp"
  mv -f -- "$tmp" "${dir}/${name}"
  echo "Stored ${name}"

  local images
  mapfile -t images < <(
    find "$dir" -maxdepth 1 -type f -name '*.img.zst' -printf '%T@ %f\n' \
      | sort -rn | cut -d ' ' -f 2-
  )
  local image
  for image in "${images[@]:keep}"
  do
    rm -f -- "${dir}/${image}"
    echo "Pruned ${image}"
  done
}

main "$@"

# vim: set ft=sh et ts=2 sw=2 :
