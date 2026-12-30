# tmux-harness-web: the agent conversations of all tmux-harness hosts in a
# browser, at tmux.<main domain>, with tmux-harness's own NixOS module (its
# docs/nix.md). Two hosts serve it (`gateways` below): the load
# balancer sends everybody to the first, and to the second while that one is away
# (services/http/tmux-harness-web.nix; tmux-harness docs/web.md, "Two gateways").
#
# Whoever gets in can run commands as the main user. The gateway signs people
# in with Kanidm itself (OIDC client tmux-harness): they must be in
# tmux-harness-users and be the main user. Only the mesh reaches this vhost,
# and only nginx the gateway's socket.
#
# It reaches the other hosts over ssh with a key of its own, which they accept
# in services/tmux-harness-web-client.nix: over NetBird, and over Tailscale
# each one that does not answer there. Not mosh (`remotes.NAME.mosh`): it
# carries no images, and a terminal over ssh comes back by itself. The session
# key is the same on both gateways, so a sign-in counts on both.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = "tmux.${config.domains.main}";
  inherit (config.services.tmux-harness.web) socket;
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
  # Turns speech into text for both (tmux-harness docs/speech.md): it has processors
  # to spare. Nobody's audio goes there before choosing it in the page's settings.
  speechHost = "rofl-wiit-01";
  health = "${lib.getExe' config.services.tmux-harness.package "tmux-harness"} health";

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
  looks = lib.mapAttrs (_: d: {
    color = d.promptColor;
    icon = d.hostIcon or null;
  }) (lib.getAttrs hosts (import ../hosts/looks.nix { inherit lib; }));
in
{
  imports = [ ./tmux-harness.nix ];

  sops.secrets."tmux-harness-web/ssh-key" = config.sops.mkHostSecret {
    restartUnits = [ "tmux-harness-web.service" ];
  };
  sops.secrets."tmux-harness-web/session-key" = config.sops.mkHostSecret {
    restartUnits = [ "tmux-harness-web.service" ];
  };

  services = {
    tmux-harness.speech.enable = hostName == speechHost;
    tmux-harness.web = {
      enable = true;
      speechHost = if hostName == speechHost then null else speechHost;
      hostNames = [ host ];
      nginx.enable = true;

      oidc = {
        issuer = "https://id.${config.domains.main}/oauth2/openid/tmux-harness";
        group = "tmux-harness-users";
        groupScope = "groups_name";
      };
      # The Android app signs in through the phone's browser (tmux-harness docs/android.md)
      appSignIn = true;
      sessionKeyFile = config.sops.secrets."tmux-harness-web/session-key".path;

      remotes = lib.genAttrs remotes (name: {
        destination = "${name}.${config.domains.netbird}";
        fallbacks = [ "${name}.${config.domains.tailscale}" ];
      });
      ssh.keyFile = config.sops.secrets."tmux-harness-web/ssh-key".path;

      unnamed = lib.head gateways;
      inherit peer looks;

      terminal = {
        fonts = {
          regular = "${font}/Regular.woff2";
          bold = "${font}/Bold.woff2";
          italic = "${font}/Italic.woff2";
          bold-italic = "${font}/BoldItalic.woff2";
        };
        # As on the phones; swipes along the rows go through the tmux windows there too
        keys = {
          keys = import ../home-manager/termuxpp/extra-keys.nix;
          swipe = {
            left.action = "next-tmux-window";
            right.action = "previous-tmux-window";
          };
        };
      };
    };

    # A service that ends is restarted by systemd; these notice one that hangs
    monit.checks =
      let
        conditions = ''
          if status != 0 for 3 cycles then restart
          if 3 restarts within 15 cycles then alert
        '';
      in
      {
        tmux-harness-web = {
          type = "program";
          path = "${health} --web ${socket}";
          group = "application";
          restartUnit = "tmux-harness-web.service";
          inherit conditions;
        };
        # The agents run in tmux and stay
        tmux-harnessd = {
          type = "program";
          path = "${health} --socket ${runtimeDir}/tmux-harness/default.sock";
          group = "application";
          restartProgram = "${pkgs.systemd}/bin/systemctl --user --machine=${user}@.host restart tmux-harnessd.service";
          inherit conditions;
        };
      };

    # Added to the module's
    nginx.virtualHosts.${host} = {
      # The load-balancer backends reach it by its mesh names.
      serverAliases = config.domains.meshHosts "tmux";
      enableACME = true;
      extraConfig = ''
        # NetBird and Tailscale only
        allow 100.64.0.0/10;
        allow fd00::/8;
        deny all;
      '';
    };
  };
}
