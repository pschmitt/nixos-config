# YourOwnWeigh is the self-hosted server for Withings scales that talk to it
# instead of the Withings cloud. The container speaks plain HTTP; nginx
# terminates TLS for one subdomain and passes the dashboard and the scale
# endpoints on. The dashboard has its own admin password, so there is no SSO
# gate: the scales must reach their endpoints without signing in.
#
# First run: read the bootstrap token with `docker logs yourownweigh` and set
# the admin password in the dashboard.
#
# An HTTPS scale only accepts handshake records of up to 4096 bytes. The ACME
# certificate for the vhost is ECDSA P-256 (the NixOS default), so the chain
# stays small. An HTTP-only scale (WS-30, or a Body Cardio before the HTTPS
# firmware) would need an extra LAN-only port-80 route without a redirect.
{ config, ... }:
let
  host = "weigh.${config.domains.main}";
  listenPort = 8780;
  containerPort = 8080;
  dataDir = "/mnt/data/srv/yourownweigh";
  containerBackend = config.virtualisation.oci-containers.backend;
  # renovate: datasource=docker depName=ghcr.io/tomanthony/yourownweigh versioning=semver-coerced
  version = "0.5.0";
in
{
  systemd = {
    services."${containerBackend}-yourownweigh" = {
      restartIfChanged = true;
      restartTriggers = [ version ];
    };

    # The container runs as uid 1000 (node).
    tmpfiles.rules = [ "d ${dataDir} 0750 1000 1000 - -" ];
  };

  virtualisation.oci-containers.containers.yourownweigh = {
    image = "ghcr.io/tomanthony/yourownweigh:${version}";
    autoStart = true;
    environment = {
      # The server only accepts requests for this origin.
      YOW_PUBLIC_ORIGIN = "https://${host}";
      TZ = config.time.timeZone;
    };
    volumes = [ "${dataDir}:/data" ];
    ports = [ "127.0.0.1:${toString listenPort}:${toString containerPort}" ];
    extraOptions = [
      "--security-opt=no-new-privileges:true"
      "--cap-drop=ALL"
    ];
  };

  # Public on purpose (no auth): the scales cannot sign in.
  services.containerServices.services.yourownweigh = {
    port = listenPort;
    hosts = [ host ];
    monitoring = {
      restart.systemdUnit = config.virtualisation.oci-containers.containers.yourownweigh.serviceName;
      failCycles = 3;
      restartLimit = {
        restarts = 3;
        cycles = 15;
      };
    };
  };
}
