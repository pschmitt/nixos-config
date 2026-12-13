{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
# Stateless sites, identical on every host that imports this module, so the
# OpenStack load balancer can send them to whichever backend is up.
let
  inherit (config.services.ha-ingress) backendPort;
  site = inputs.pschmitt-dev.packages.${pkgs.stdenv.hostPlatform.system}.default;
  resume = "https://p.schmi.tt/resume-pschmitt-2024.pdf";
  github = "301 https://github.com/pschmitt";

  sites = {
    "pschmitt.dev".locations = {
      "/".root = site;
      "= /gh".return = github;
      "= /github".return = github;
      "= /gpg".return = "301 https://keybase.io/pschmitt/key.asc";
      "= /mastodon".return = "301 https://fosstodon.org/@pschmitt";
      "= /n".return = "301 https://go.nordvpn.net/aff_c?offer_id=15&aff_id=80335&url_id=902";
      "= /nordvpn".return = "301 https://go.nordvpn.net/aff_c?offer_id=15&aff_id=80335&url_id=902";
      "= /resume".return = "302 ${resume}";
      "= /cv".return = "302 ${resume}";
      "= /lebenslauf".return = "302 ${resume}";
      "= /tldr".return = "302 https://p.schmi.tt/resume-pschmitt-2024-tldr.pdf";
      "= /resume.json".return =
        "301 https://gist.githubusercontent.com/pschmitt/0ab646d4a39b16393db354c6e1082305/raw";
      "= /ssh".return = "301 https://github.com/pschmitt.keys";
      "= /twitter".return = "301 https://twitter.com/pppschmitt";
    };
    "p.${config.domains.main}".locations."/".root = site;
    "p.schmi.tt".locations."/".root = site;
    "philipp.schmi.tt".locations."/".root = site;
    "gh.pschmitt.dev".locations."/".return = github;
    "github.pschmitt.dev".locations."/".return = github;
    "schmitt.co".locations."/".return = "200 'greetings, from schmitt.co'";
  };
in
{
  imports = [ ../../modules/ha-ingress.nix ];

  services.ha-ingress.hostnames = lib.optionals (backendPort != null) (lib.attrNames sites);

  services.nginx.virtualHosts = lib.mkMerge (
    lib.mapAttrsToList (
      name: vhost:
      {
        ${name} = vhost // {
          enableACME = true;
          forceSSL = true;
        };
      }
      // lib.optionalAttrs (backendPort != null) {
        "ha-ingress-${name}" = vhost // {
          serverName = name;
          useACMEHost = name;
          onlySSL = true;
          listen = [
            {
              addr = "0.0.0.0";
              port = backendPort;
              ssl = true;
            }
          ];
        };
      }
    ) sites
  );
}
