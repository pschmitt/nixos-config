{
  config,
  ...
}:
let
  listenPort = 19462;
  hostName = "whoami.${config.domains.main}";
in
{
  services.whoami = {
    enable = true;
    port = listenPort;
    extraArgs = [ "--verbose" ];
  };

  systemd.services.whoami = {
    environment.HOSTNAME = config.networking.hostName;
    serviceConfig = {
      IPAddressDeny = "any";
      IPAddressAllow = "localhost";
    };
  };

  services.containerServices.services.whoami = {
    port = listenPort;
    hosts = [ hostName ];
    monitoring = {
      restart.systemdUnit = "whoami.service";
      timeout = 15;
      failCycles = 3;
      restartLimit = {
        restarts = 3;
        cycles = 15;
      };
    };
  };

}
