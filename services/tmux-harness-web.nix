# tmux-harness-web: the agent conversations of all tmux-harness hosts in a
# browser, at tmux.<main domain>. Two hosts serve it (`gateways` below): the load
# balancer sends everybody to the first, and to the second while that one is away
# (services/http/tmux-harness-web.nix; tmux-harness docs/web.md, "Two gateways").
#
# Whoever gets in can run commands as the main user. The gateway signs people
# in with Kanidm itself (OIDC client tmux-harness): they must be in
# tmux-harness-users and be the main user. Only the mesh reaches this vhost,
# and only nginx the gateway's socket.
#
# It reaches the other hosts over ssh with an ssh_config and a key of its own,
# which they accept in services/tmux-harness-web-client.nix: over NetBird, and
# over Tailscale each one that does not answer there. Not mosh
# (`--mosh NAME`): it carries no images, and a terminal over ssh comes back by
# itself. The session key is the same on both gateways, so a sign-in counts on both.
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

  inherit (config.home-manager.users.${user}.programs.tmux-harness) hosts;
  inherit (config.networking) hostName;
  remotes = lib.remove hostName hosts;
  # The preferred one first. Conversations of that host have no host in their
  # ids: changing it breaks links, drafts and pins.
  gateways = [
    "fnuc"
    "rofl-wiit-01"
  ];
  peer = lib.head (lib.remove hostName gateways);
  # Succeeds when a host has to be reached over Tailscale, because it does not
  # answer over NetBird. ssh asks at every start, also when it only joins the
  # connection that is open: that one has its way already. `timeout` covers a
  # name that does not resolve.
  viaTailscale = pkgs.writeShellApplication {
    name = "tmux-harness-web-via-tailscale";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.netcat-openbsd
    ];
    text = ''
      host="$1"

      if [[ -S "''${RUNTIME_DIRECTORY:-/run/tmux-harness-web}/$host.ctl" ]]
      then
        exit 1
      fi

      ! timeout 3 nc -z "$host.${config.domains.netbird}" 22 2>/dev/null
    '';
  };
  # Succeeds when something answers HTTP on a Unix socket, with a page or a
  # redirect (to the sign-in). Monit itself only tests sockets of processes.
  answers = pkgs.writeShellApplication {
    name = "tmux-harness-answers";
    runtimeInputs = [ pkgs.curl ];
    text = ''
      code="$(curl --silent --output /dev/null --max-time 10 --write-out '%{http_code}' --unix-socket "$1" "$2" || true)"
      printf 'HTTP %s\n' "$code"
      [[ "$code" == [23]?? ]]
    '';
  };
  sshConfig = pkgs.writeText "tmux-harness-web-ssh_config" (
    lib.concatMapStrings (name: ''
      Match originalhost ${name} exec "${lib.getExe viaTailscale} ${name}"
        HostName ${name}.${config.domains.tailscale}
      Host ${name}
        HostName ${name}.${config.domains.netbird}
        HostKeyAlias ${name}.${config.domains.netbird}
    '') remotes
    + ''
      Host *
        User ${user}
        # Set by systemd (LoadCredential below)
        IdentityFile ''${CREDENTIALS_DIRECTORY}/ssh-key
        IdentitiesOnly yes
        IdentityAgent none
        CertificateFile none
        PreferredAuthentications publickey
        StrictHostKeyChecking yes
        GlobalKnownHostsFile /etc/ssh/ssh_known_hosts
        UserKnownHostsFile /dev/null
        UpdateHostKeys no
        ForwardAgent no
        ForwardX11 no
        PermitLocalCommand no
        StreamLocalBindMask 0177
    ''
  );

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

  # Icon and color of each host, as set in hosts/<host>/prompt.nix
  looks = (pkgs.formats.json { }).generate "tmux-harness-web-looks.json" (
    lib.mapAttrs (
      _: d:
      { color = d.promptColor; } // lib.optionalAttrs (d.hostIcon or null != null) { icon = d.hostIcon; }
    ) (lib.getAttrs hosts (import ../hosts/looks.nix { inherit lib; }))
  );

  # As on the phones; swipes along the rows go through the tmux windows there too
  keys = (pkgs.formats.json { }).generate "tmux-harness-web-keys.json" {
    keys = import ../home-manager/termuxpp/extra-keys.nix;
    swipe = {
      left.action = "next-tmux-window";
      right.action = "previous-tmux-window";
    };
  };
in
{
  sops.secrets."tmux-harness-web/ssh-key" = config.sops.mkHostSecret {
    restartUnits = [ "tmux-harness-web.service" ];
  };
  sops.secrets."tmux-harness-web/session-key" = config.sops.mkHostSecret {
    restartUnits = [ "tmux-harness-web.service" ];
  };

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
    # The terminals are clients of the user's tmux server, or of another
    # host's over ssh
    path = [
      config.programs.ssh.package
      pkgs.tmux
    ];
    # Also without a visitor: the gateways keep each other up to date, and the
    # second one sends the notifications while the first is away
    wantedBy = [ "multi-user.target" ];
    requires = [ "tmux-harness-web.socket" ];
    after = [ "tmux-harness-web.socket" ];
    serviceConfig = {
      ExecStart = lib.escapeShellArgs (
        [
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
          "--terminal-keys"
          "${keys}"
          "--oidc-issuer"
          "https://id.${config.domains.main}/oauth2/openid/tmux-harness"
          "--oidc-client"
          "tmux-harness"
          "--oidc-group"
          "tmux-harness-users"
          "--oidc-group-scope"
          "groups_name"
          "--session-key"
          "%d/session-key"
          "--host-looks"
          "${looks}"
          "--name"
          hostName
          "--unnamed"
          (lib.head gateways)
          "--peer"
          peer
          "--ssh"
          "ssh -F ${sshConfig}"
        ]
        ++ lib.concatMap (name: [
          "--remote"
          name
        ]) remotes
      );
      LoadCredential = [
        "ssh-key:${config.sops.secrets."tmux-harness-web/ssh-key".path}"
        "session-key:${config.sops.secrets."tmux-harness-web/session-key".path}"
      ];
      # The ssh connections' control and forwarded sockets, and the one for the
      # other gateway
      RuntimeDirectory = "tmux-harness-web";
      RuntimeDirectoryMode = "0700";
      # Paired apps, notifications, moves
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

  # A service that ends is restarted by systemd; these notice one that hangs
  services.monit.checks =
    let
      conditions = ''
        if status != 0 for 3 cycles then restart
        if 3 restarts within 15 cycles then alert
      '';
    in
    {
      tmux-harness-web = {
        type = "program";
        path = "${lib.getExe answers} ${socket} http://${host}/";
        group = "application";
        restartUnit = "tmux-harness-web.service";
        inherit conditions;
      };
      # The agents run in tmux and stay
      tmux-harnessd = {
        type = "program";
        path = "${lib.getExe answers} ${runtimeDir}/tmux-harness/default.sock http://localhost/v1/health";
        group = "application";
        restartProgram = "${pkgs.systemd}/bin/systemctl --user --machine=${user}@.host restart tmux-harnessd.service";
        inherit conditions;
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
        # The gateway is gone, unlike its own 502 for a host that is off: tells
        # the load balancer to ask the other one
        error_page 502 504 =504 /gone;
      '';
    };
    locations."= /gone" = {
      return = "504";
      extraConfig = "internal;";
    };
  };
}
