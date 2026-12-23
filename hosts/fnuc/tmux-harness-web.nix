# tmux-harness-web: this host's agent conversations in a browser, at
# tmux.<main domain> (nginx here and on the load-balancer backends,
# services/http/tmux-harness-web.nix).
#
# Whoever gets in can run commands as the main user. The gateway signs people
# in with Kanidm itself (OIDC client tmux-harness): they must be in
# tmux-harness-users and be the main user. Only the mesh reaches this vhost,
# and only nginx the gateway's socket.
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
  inherit (config.home-manager.users.${user}.host) uid;
  runtimeDir = "/run/user/${toString uid}";
  # The terminals' font. Licensed, so it is only served behind the sign-in; as
  # woff2 it is less than half the size.
  font = pkgs.runCommand "tmux-harness-web-font" { nativeBuildInputs = [ pkgs.woff2 ]; } ''
    mkdir "$out"
    for style in Regular Bold Italic BoldItalic
    do
      install -m 0644 "${pkgs.ComicCodeNF}/share/fonts/opentype/ComicCodeNerdFont-$style-resized.otf" "$style.otf"
      woff2_compress "$style.otf"
      install -m 0444 "$style.woff2" "$out/"
    done
  '';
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
    # The terminals are clients of the user's tmux server
    path = [ pkgs.tmux ];
    requires = [ "tmux-harness-web.socket" ];
    after = [ "tmux-harness-web.socket" ];
    serviceConfig = {
      ExecStart = lib.escapeShellArgs [
        (lib.getExe' pkgs.tmux-harness "tmux-harness-web")
        "--daemon"
        "${runtimeDir}/tmux-harness/default.sock"
        "--tmux"
        "${runtimeDir}/tmux-${toString uid}/default"
        "--host"
        host
        "--user"
        user
        "--terminal-font"
        "regular=${font}/Regular.woff2"
        "--terminal-font"
        "bold=${font}/Bold.woff2"
        "--terminal-font"
        "italic=${font}/Italic.woff2"
        "--terminal-font"
        "bold-italic=${font}/BoldItalic.woff2"
        "--oidc-issuer"
        "https://id.${config.domains.main}/oauth2/openid/tmux-harness"
        "--oidc-client"
        "tmux-harness"
        "--oidc-group"
        "tmux-harness-users"
        "--oidc-group-scope"
        "groups_name"
      ];
      # The key that signs the sessions
      StateDirectory = "tmux-harness-web";
      StateDirectoryMode = "0700";
      User = user;
      Restart = "on-failure";
      RestartSec = "5s";
      # Unix sockets (nginx's, the daemon's, tmux's), and Kanidm.
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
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
