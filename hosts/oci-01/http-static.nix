{
  imports = [
    ../../services/http
    ../../services/http/static-sites.nix
  ];

  services.monit.checks = {
    oci-01-http-static = {
      type = "host";
      address = "127.0.0.1";
      group = [
        "nginx"
        "services"
      ];
      conditions = ''
        if failed
          port 8443
          protocol https
          with hostheader "pschmitt.dev"
          request "/"
          with timeout 10 seconds
        for 3 cycles
        then alert
      '';
    };
  };
}
