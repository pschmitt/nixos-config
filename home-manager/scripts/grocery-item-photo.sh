#!/usr/bin/env bash

# Product pack shot for a shopping list item, from the REWE shop search.

usage() {
  cat <<EOF
Usage: $(basename "$0") [--json] ITEM

Show a supermarket (REWE) product photo for ITEM, German or English.

  --json      print the matched product as JSON instead of the image
  -h, --help  show this help
EOF
}

# English -> German; German words pass through. Falls back to the input.
translate_term() {
  local out
  if out=$(curl -sf -m 10 -A 'Mozilla/5.0' -G \
      https://clients5.google.com/translate_a/t \
      -d client=dict-chrome-ex -d sl=en -d tl=de \
      --data-urlencode "q=$1" | jq -re '.[0] | strings')
  then
    printf '%s\n' "$out"
  else
    printf '%s\n' "$1"
  fi
}

# First search hit that has an image, as a JSON object.
search_product() {
  local query="$1"
  local term="$2"

  curl -sfS -m 20 -A 'Mozilla/5.0' -G https://www.rewe.de/shop/api/products \
    --data-urlencode "search=$term" -d objectsPerPage=10 |
    jq -e --arg query "$query" --arg term "$term" '
      first(
        ._embedded.products[]
        | {name: .productName, image: .media.images[0]._links.self.href}
        | select(.image != null)
      )
      | {query: $query, term: $term, source: "rewe"} + .
      | .image += "?resize=600px:600px"'
}

# Global: the EXIT trap runs after main's locals are gone.
TMP_IMAGE=""

show_image() {
  TMP_IMAGE=$(mktemp --suffix=.png) || return 1
  curl -sfS -m 20 -o "$TMP_IMAGE" "$1" || return 1
  timg -pk "$TMP_IMAGE"
}

main() {
  local json=""
  local -a words=()

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      --json)
        json=1
        shift
        ;;
      --)
        shift
        words+=("$@")
        break
        ;;
      -*)
        usage >&2
        return 2
        ;;
      *)
        words+=("$1")
        shift
        ;;
    esac
  done

  if [[ "${#words[@]}" -eq 0 ]]
  then
    usage >&2
    return 2
  fi

  local query="${words[*]}"
  local term product
  term=$(translate_term "$query")

  if ! product=$(search_product "$query" "$term")
  then
    printf 'No product photo found for "%s" (searched: %s)\n' "$query" "$term" >&2
    return 1
  fi

  if [[ -n "$json" ]]
  then
    printf '%s\n' "$product"
    return 0
  fi

  jq -r '"\(.name)  (searched: \(.term))"' <<< "$product" >&2
  show_image "$(jq -r .image <<< "$product")"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  trap '[[ -z "$TMP_IMAGE" ]] || rm -f -- "$TMP_IMAGE"' EXIT
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
