{
  config,
  pkgs,
  ...
}:
{
  sops.secrets = {
    "cloudflare/email" = { };
    "cloudflare/api_key" = { };
    "htpasswd" = {
      owner = "nginx";
      group = "nginx";
    };
  };

  security.acme = {
    acceptTerms = true;
    defaults = {
      email = config.mainUser.email.personal;
      dnsProvider = "cloudflare";
      dnsResolver = "1.1.1.1:53";
      # FIXME we have to forcefully set webroot to null, otherwise a nixpkgs
      # assert will fail
      webroot = null;
      credentialFiles = {
        "CLOUDFLARE_EMAIL_FILE" = config.sops.secrets."cloudflare/email".path;
        "CLOUDFLARE_API_KEY_FILE" = config.sops.secrets."cloudflare/api_key".path;
      };
    };
  };

  services.nginx = {
    enable = true;
    package = pkgs.nginxStable.override {
      modules = [
        pkgs.nginxModules.fancyindex
        pkgs.nginxModules.zstd
      ];
    };

    recommendedTlsSettings = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;
    recommendedProxySettings = true;

    # Unlimited file sizes
    clientMaxBodySize = "0";
  };

  # systemd counts nginx as started before it has bound its ports. A reload in
  # that window (nginx-config-reload on a deploy) kills it: `nginx -t` takes the
  # ports first, and SIGHUP has no handler yet. nginx writes its PID once both
  # are in place; `nginx -t` only leaves an empty file.
  # Do not check $MAINPID with `kill -0`: this can run before the new process has
  # switched from root to the nginx user, and EPERM then looks like a dead nginx.
  systemd.services.nginx.serviceConfig.ExecStartPost = pkgs.writeShellScript "nginx-wait-ready" ''
    for _ in {1..300}
    do
      if [[ "$(</run/nginx/nginx.pid)" == "$MAINPID" ]]
      then
        exit 0
      fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done 2>/dev/null

    echo "nginx did not become ready within 30s" >&2
    exit 1
  '';

  networking.firewall = {
    allowedTCPPorts = [
      80
      443
    ];
  };

  services.monit.checks = {
    nginx = {
      type = "program";
      path = "${pkgs.systemd}/bin/systemctl is-active nginx";
      group = [
        "nginx"
        "services"
      ];
      restartUnit = "nginx";
      conditions = ''
        if status > 0 then restart
        if 5 restarts within 10 cycles then alert
      '';
    };
  };
}
