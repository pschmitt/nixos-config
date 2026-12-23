# tmux-harness-web: this host's agent conversations in a browser, at
# tmux.<main domain> (nginx here and on the load-balancer backends,
# services/http/tmux-harness-web.nix).
#
# Whoever gets in can run commands as the main user, hence three checks:
# only the mesh reaches this vhost, the Kanidm gate admits
# tmux-harness-users, and the gateway itself only accepts the main user in
# the Remote-User header. It listens on a Unix socket that only nginx can
# open, so no other local user can send that header.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "tmux.${config.domains.main}";
  socket = "/run/tmux-harness-web.sock";
  user = config.mainUser.username;
  runtimeDir = "/run/user/${toString config.home-manager.users.${user}.host.uid}";
in
{
  systemd.sockets.tmux-harness-web = {
    description = "tmux-harness web UI socket";
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = socket;
      SocketUser = config.services.nginx.user;
      SocketMode = "0600";
    };
  };

  systemd.services.tmux-harness-web = {
    description = "tmux-harness web UI";
    requires = [ "tmux-harness-web.socket" ];
    after = [ "tmux-harness-web.socket" ];
    serviceConfig = {
      ExecStart = lib.escapeShellArgs [
        (lib.getExe' pkgs.tmux-harness "tmux-harness-web")
        "--daemon"
        "${runtimeDir}/tmux-harness/default.sock"
        "--host"
        host
        "--user"
        user
      ];
      User = user;
      Restart = "on-failure";
      RestartSec = "5s";
      # It only talks to Unix sockets: nginx's and the daemon's.
      PrivateNetwork = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      InaccessiblePaths = [ "/home" ];
      ProtectSystem = "strict";
      PrivateTmp = true;
      PrivateDevices = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallArchitectures = "native";
    };
  };

  services.nginx.virtualHosts.${host} = {
    # The load-balancer backends reach it by its mesh names.
    serverAliases = config.domains.meshHosts "tmux";
    enableACME = true;
    forceSSL = true;
    sso = {
      enable = true;
      kanidmGroup = "tmux-harness-users";
      displayName = "tmux";
      haIngressBypass = false;
    };
    extraConfig = ''
      # NetBird and Tailscale only
      allow 100.64.0.0/10;
      allow fd00::/8;
      deny all;
    '';
    locations."/" = {
      proxyPass = "http://unix:${socket}";
      proxyWebsockets = true;
      recommendedProxySettings = true;
      extraConfig = ''
        # Live conversations stay open.
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        proxy_buffering off;
      '';
    };
  };
}
