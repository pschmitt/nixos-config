#!/usr/bin/env bash
# Sign a TECHO5 manifest for a custom update server: an ed25519 signature, in
# base64, over a fixed prefix and the manifest (CustomDomain in upstream's
# echod/internal/update/custom.go).

usage() {
  echo "Usage: $(basename "$0") MANIFEST SIGNATURE"
  echo "Environment: PUBLIC_KEY, CREDENTIALS_DIRECTORY (with signing-key)"
}

main() {
  if [[ $# -ne 2 || -z "${PUBLIC_KEY:-}" || -z "${CREDENTIALS_DIRECTORY:-}" ]]
  then
    usage >&2
    return 2
  fi

  local manifest="$1"
  local signature="$2"
  local key="${CREDENTIALS_DIRECTORY}/signing-key"

  # The clock only knows this public key, so another private key must not pass.
  local public_key
  public_key="$(openssl pkey -in "$key" -pubout -outform DER | tail -c 32 | base64)"
  if [[ "$public_key" != "$PUBLIC_KEY" ]]
  then
    echo "the signing key does not belong to the configured public key" >&2
    return 1
  fi

  local tmp
  tmp="$(mktemp -d)"
  {
    printf 'TECHO5 custom manifest v1\n'
    cat "$manifest"
  } > "${tmp}/message"
  openssl pkeyutl -sign -rawin -inkey "$key" -in "${tmp}/message" -out "${tmp}/raw"

  # Replace it in one step: the clock may ask at any time.
  base64 -w0 "${tmp}/raw" > "${signature}.new"
  chmod 0644 "${signature}.new"
  mv "${signature}.new" "$signature"
  rm -r "$tmp"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
