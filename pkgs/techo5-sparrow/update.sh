#!/usr/bin/env bash
# Point pins.json at TECHO5's latest release, or at the tag given as an
# argument. The root filesystem's hash comes from the release's manifest, which
# must carry the project's signature.

REPO=HuskerMinion/techo5
# releaseKey in upstream's echod/internal/update/trust.go
RELEASE_KEY='KVUuQUbhyKwPBbIneqFEvXYSI+3Hkfu/heCTy5YNVMk='

github_api() {
  local -a auth=()
  if [[ -n "${GITHUB_TOKEN:-}" ]]
  then
    # From a file descriptor: arguments are visible to other processes.
    auth=(--header @<(printf 'Authorization: Bearer %s\n' "$GITHUB_TOKEN"))
  fi
  curl -fsSL "${auth[@]}" "https://api.github.com/repos/${REPO}/$1"
}

main() {
  local pins package tmp
  package="$(git rev-parse --show-toplevel)/pkgs/techo5-sparrow"
  pins="${package}/pins.json"
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT

  github_api "releases/${1:+tags/}${1:-latest}" > "${tmp}/release.json"
  local tag date
  tag="$(jq -er .tag_name "${tmp}/release.json")"
  date="$(jq -er .published_at "${tmp}/release.json")"

  if [[ "$tag" == "$(jq -r .tag "$pins")" && -z "${1:-}" ]]
  then
    echo "techo5-sparrow is already at ${tag}" >&2
    return 0
  fi

  local file
  for file in manifest.json manifest.json.sig
  do
    curl -fsSL -o "${tmp}/${file}" \
      "https://github.com/${REPO}/releases/download/${tag}/${file}"
  done
  {
    # DER header of an ed25519 public key
    printf '\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'
    base64 -d <<< "$RELEASE_KEY"
  } > "${tmp}/key.der"
  base64 -d "${tmp}/manifest.json.sig" > "${tmp}/sig"
  openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey "${tmp}/key.der" \
    -in "${tmp}/manifest.json" -sigfile "${tmp}/sig" >&2

  # The signature covers the version, not the tag it was downloaded from.
  if [[ "$(jq -r .version "${tmp}/manifest.json")" != "$tag" ]]
  then
    echo "the manifest of ${tag} is for another version" >&2
    return 1
  fi

  local rootfs_hash src_path src_hash board_hash
  rootfs_hash="$(nix hash convert --hash-algo sha256 --to sri \
    "$(jq -er .rootfs.arm.sha256 "${tmp}/manifest.json")")"
  nix flake prefetch --json "github:${REPO}/${tag}" > "${tmp}/src.json"
  src_hash="$(jq -er .hash "${tmp}/src.json")"
  src_path="$(jq -er .storePath "${tmp}/src.json")"
  board_hash="$(nix hash path "${src_path}/tools/linux/sparrow")"

  cp "$pins" "${tmp}/old.json"
  write_pins() {
    jq -n --arg tag "$tag" --arg date "$date" --arg srcHash "$src_hash" \
      --arg boardHash "$board_hash" --arg rootfsHash "$rootfs_hash" \
      --arg vendorHash "$1" \
      '{$tag, $date, $srcHash, $boardHash, $rootfsHash, $vendorHash}' > "$pins"
  }

  # The Go modules' hash is only known once they are fetched.
  write_pins ""
  local vendor_hash
  vendor_hash="$(nix build --no-link \
    "$(dirname "$(dirname "$package")")#techo5-sparrow.goModules" 2>&1 |
    tee "${tmp}/vendor.log" | sed -n 's/^ *got: *//p')" || true
  if [[ "$vendor_hash" != sha256-* ]]
  then
    cp "${tmp}/old.json" "$pins"
    cat "${tmp}/vendor.log" >&2
    return 1
  fi
  write_pins "$vendor_hash"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  set -euo pipefail
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
