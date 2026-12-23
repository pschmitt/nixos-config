# Hold the reverse tunnel over the first mesh route that works. When it ends,
# the next route is tried; after the last one systemd starts over.
read -ra routes <<< "$HUB_ROUTES"

for route in "${routes[@]}"
do
  echo "Connecting to $route"
  ssh -F none -N -T \
    -i "$CREDENTIALS_DIRECTORY/identity" \
    -o IdentitiesOnly=yes \
    -o BatchMode=yes \
    -o HostKeyAlias="$HUB_ALIAS" \
    -o UserKnownHostsFile="$KNOWN_HOSTS" \
    -o GlobalKnownHostsFile=/dev/null \
    -o StrictHostKeyChecking=yes \
    -o ConnectTimeout=10 \
    -o ServerAliveInterval=15 \
    -o ServerAliveCountMax=3 \
    -o ExitOnForwardFailure=yes \
    -R "127.0.0.1:${REMOTE_PORT}:127.0.0.1:5555" \
    "${TUNNEL_USER}@${route}" || true
done
