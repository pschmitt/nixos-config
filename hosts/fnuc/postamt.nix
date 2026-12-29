# postamt: the parcel counter for the neighbours (github:pschmitt/postamt).
# Scan parcels taken in for the neighbours, hand them out, and show what is
# waiting on the e-ink display at the door.
#
# postamt.<main domain> and postamt.fnuc.<mesh domains>. At home the router
# (and this host's AdGuard) resolve the public name to this host, and the
# home LAN needs no sign-in (nginx sets X-Postamt-Anonymous). Everyone else,
# the load balancer included (it comes in over the mesh,
# services/http/postamt.nix), signs in with Kanidm (OIDC client postamt,
# group postamt-users). The door display (/display*) answers the home LAN
# only, without a token.
{
  config,
  inputs,
  lib,
  ...
}:
let
  port = 7790;
  publicHost = "postamt.${config.domains.main}";
  meshHosts = config.domains.meshHosts "postamt";
  homeLan = lib.filter (net: net != null) [
    config.networking.homeLan.cidr
    config.networking.homeLan.cidr6
  ];
  allowFrom = homeLan ++ [
    # NetBird and Tailscale (IPv4)
    "100.64.0.0/10"
    # Unique local IPv6: NetBird and Tailscale, never the internet
    "fd00::/8"
  ];
  proxy = extra: {
    proxyPass = "http://127.0.0.1:${toString port}";
    recommendedProxySettings = true;
    extraConfig = ''
      proxy_set_header X-Postamt-Anonymous $postamt_anonymous;
    ''
    + extra;
  };
in
{
  imports = [ inputs.postamt.nixosModules.default ];

  services = {
    postamt = {
      enable = true;
      # Label photos read by RapidOCR (PaddleOCR models), Tesseract as the
      # fallback: 19 of 20 addresses read instead of 13, in half the time.
      ocr.engine = "rapidocr";
      settings = {
        listen = "127.0.0.1:${toString port}";
        display = {
          subtitle = "Paketannahme bei Schmitt";
          footer = "Pakete-Kita: Abholung jederzeit!";
        };
        # Seeed OpenDisplay 4.26" mono kit: /display/opendisplay.png.
        displays.opendisplay = {
          width = 800;
          height = 480;
          depth = 1;
          # "Update display now" in the app, through the webhook below.
          refresh = true;
        };
        # The same panel hung upright: /display/opendisplay-portrait.png.
        displays.opendisplay-portrait = {
          width = 800;
          height = 480;
          rotate = 90;
          depth = 1;
        };
        # Home Assistant refreshes the display's etag and uploads the new
        # image (automation postamt_opendisplay, webhook id "postamt").
        webhook.url = "http://${config.networking.homeLan.homeAssistant}:8123/api/webhook/postamt";
        auth = {
          issuer_url = "https://id.${config.domains.main}/oauth2/openid/postamt";
          client_id = "postamt";
          allowed_groups = [ "postamt-users" ];
          groups_scope = "groups_name";
          allowed_hosts = [ publicHost ] ++ meshHosts;
          trusted_anonymous_header = "X-Postamt-Anonymous";
        };
      };
    };

    # Set by nginx from the client address, never passed on from the client.
    nginx.appendHttpConfig = ''
      geo $postamt_anonymous {
        default "";
        ${lib.concatMapStrings (net: "${net} 1;\n") homeLan}
      }
    '';

    nginx.virtualHosts.${publicHost} = {
      serverAliases = meshHosts;
      enableACME = true;
      forceSSL = true;
      extraConfig = ''
        ${lib.concatMapStrings (net: "allow ${net};\n") allowFrom}
        deny all;
      '';
      locations = {
        # Live updates (server-sent events): no buffering.
        "/" = proxy ''
          proxy_buffering off;
          proxy_read_timeout 1h;
        '';
        # The door display: the Kindle and Home Assistant, at home only.
        "~ ^/display(/[a-z0-9-]+)?(\\.(png|svg|json))?$" = proxy ''
          ${lib.concatMapStrings (net: "allow ${net};\n") homeLan}
          deny all;
        '';
      };
    };
  };
}
