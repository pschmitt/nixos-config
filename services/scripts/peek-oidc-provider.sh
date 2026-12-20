#!/usr/bin/env bash
# Register (or update) Kanidm as a custom OIDC provider in Peek's Supabase
# Auth through its admin API. Secrets are read from files and handed to curl
# through stdin/temp files, never on the command line.
#
# Environment: GATEWAY_URL, IDENTIFIER, PROVIDER_NAME, ISSUER, CLIENT_ID,
# SERVICE_ROLE_KEY_FILE, CLIENT_SECRET_FILE.

umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

key=$(<"$SERVICE_ROLE_KEY_FILE")
printf 'header = "apikey: %s"\nheader = "Authorization: Bearer %s"\n' \
  "$key" "$key" > "$tmp/curl.conf"
unset key

api() {
  curl --silent --show-error --fail-with-body --config "$tmp/curl.conf" "$@"
}

base="${GATEWAY_URL}/auth/v1/admin/custom-providers"

for _ in $(seq 1 60)
do
  if api --output /dev/null "$base"
  then
    break
  fi
  sleep 5
done

jq --null-input \
  --arg identifier "$IDENTIFIER" \
  --arg name "$PROVIDER_NAME" \
  --arg issuer "$ISSUER" \
  --arg client_id "$CLIENT_ID" \
  --rawfile client_secret "$CLIENT_SECRET_FILE" \
  '{
    provider_type: "oidc",
    identifier: $identifier,
    name: $name,
    issuer: $issuer,
    client_id: $client_id,
    client_secret: ($client_secret | rtrimstr("\n")),
    scopes: ["openid", "profile", "email"],
    pkce_enabled: true,
    enabled: true
  }' > "$tmp/body.json"

if api "$base" | jq --exit-status --arg id "$IDENTIFIER" \
  '[.. | objects | select(.identifier? == $id)] | length > 0' >/dev/null
then
  # provider_type and identifier cannot be updated.
  jq 'del(.provider_type, .identifier)' "$tmp/body.json" > "$tmp/update.json"
  api --request PUT --header 'Content-Type: application/json' \
    --data-binary "@$tmp/update.json" --output /dev/null \
    "$base/$IDENTIFIER"
  echo "Updated OIDC provider $IDENTIFIER"
else
  api --request POST --header 'Content-Type: application/json' \
    --data-binary "@$tmp/body.json" --output /dev/null "$base"
  echo "Created OIDC provider $IDENTIFIER"
fi
