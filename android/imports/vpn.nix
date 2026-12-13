# VPN/mesh-networking apps, imported by zf10 -- currently the only device
# that wants them, split into its own category file rather than assuming
# every device does.
_: {
  apps = {
    "io.netbird.client" = {
      name = "NetBird";
      profile = "all";
    };
    "com.tailscale.ipn" = {
      name = "Tailscale";
    };
  };
}
