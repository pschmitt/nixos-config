# Lets the tmux-harness web UI (tmux-harness-web.nix) show this host's
# conversations and terminals. Its keys, one of each gateway, are for the main
# user only, and only from the mesh; they need a terminal and the forwarding of
# the daemon's socket.
{ config, lib, ... }:
let
  keys = {
    fnuc = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOm0F1fggVyElNeWbDo9FFDMX9RLP+NWcOB/AIwRHuti";
    rofl-wiit-01 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILR4IA7cSqLwkxwfB4QZU7Di+at29nwXolebQxea5wO3";
  };
in
{
  imports = [ ./tmux-harness.nix ];

  services.tmux-harness.gatewayKeys = lib.mapAttrsToList (gateway: key: {
    key = "${key} tmux-harness-web@${gateway}";
    # NetBird and Tailscale
    from = [
      "100.64.0.0/10"
      "fd00::/8"
    ];
  }) (removeAttrs keys [ config.networking.hostName ]);
}
