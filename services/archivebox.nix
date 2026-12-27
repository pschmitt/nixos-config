{
  config,
  lib,
  pkgs,
  ...
}:
let
  backend = config.virtualisation.oci-containers.backend;
  networkUnits = map (n: config.virtualisation.oci-containers.ensureNetworks.${n}.unit) [
    "archivebox_default"
    "archivebox_dns"
  ];
  # renovate: datasource=docker depName=archivebox/archivebox
  archiveboxVersion = "0.9.77";
  # Docker's host-gateway address. Bind Sonic here so only local containers
  # and the host can connect through the firewall rule below.
  sonicHost = "172.17.0.1";
  sonicPort = 1491;
  archiveboxPort = 27244;
  # ArchiveBox 0.9.70's webserver listens on 5797 in the container.
  archiveboxContainerPort = 5797;
  piholePort = 8090;
  piholeAddress = "10.27.24.53";
  units = map (name: "${backend}-${name}") [
    "archivebox"
    "archivebox-scheduler"
  ];
in
{
  sops.secrets = {
    "compose/archivebox/admin-password" = config.sops.mkHostSecret {
      restartUnits = [ "${backend}-archivebox.service" ];
    };
    "compose/archivebox/search-password" = config.sops.mkHostSecret {
      restartUnits = [
        "${backend}-archivebox.service"
        "sonic-server.service"
      ];
    };
    "compose/archivebox/pihole-password" = config.sops.mkHostSecret {
      restartUnits = [ "pihole-ftl.service" ];
    };
  };

  sops.templates = {
    "compose/archivebox.env".content = ''
      ADMIN_PASSWORD=${config.sops.placeholder."compose/archivebox/admin-password"}
      SEARCH_BACKEND_PASSWORD=${config.sops.placeholder."compose/archivebox/search-password"}
    '';
    "compose/archivebox-pihole.env".content = ''
      FTLCONF_webserver_api_password=${config.sops.placeholder."compose/archivebox/pihole-password"}
    '';
    "compose/archivebox-sonic.env".content = ''
      SONIC_CHANNEL__AUTH_PASSWORD=${config.sops.placeholder."compose/archivebox/search-password"}
    '';
  };

  virtualisation.oci-containers.ensureNetworks = {
    archivebox_default = { };
    archivebox_dns.extraArgs = [
      "--subnet"
      "10.27.24.0/24"
    ];
  };

  systemd.services = lib.mkMerge [
    (lib.genAttrs units (_unit: {
      requires = networkUnits;
      after = networkUnits;
      restartIfChanged = true;
      restartTriggers = [ archiveboxVersion ];
    }))

    {
      archivebox-dns-address = {
        description = "Assign the ArchiveBox Pi-hole DNS address";
        after = networkUnits;
        requires = networkUnits;
        partOf = [ "pihole-ftl.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${lib.getExe' pkgs.iproute2 "ip"} address replace ${piholeAddress}/32 dev lo";
          ExecStop = "${lib.getExe' pkgs.iproute2 "ip"} address del ${piholeAddress}/32 dev lo";
        };
      };
      pihole-ftl = {
        after = [ "archivebox-dns-address.service" ];
        requires = [ "archivebox-dns-address.service" ];
        unitConfig.ConditionPathExists = "${config.services.pihole-ftl.stateDirectory}/gravity.db";
        serviceConfig.EnvironmentFile = config.sops.templates."compose/archivebox-pihole.env".path;
      };
      sonic-server = {
        after = [ "docker.service" ];
        requires = [ "docker.service" ];
        serviceConfig.EnvironmentFile = config.sops.templates."compose/archivebox-sonic.env".path;
      };
      "${backend}-archivebox" = {
        after = [ "sonic-server.service" ];
        wants = [ "sonic-server.service" ];
      };
    }
  ];

  networking.firewall.extraInputRules = ''
    iifname "br-*" ip daddr ${piholeAddress} udp dport 53 accept
    iifname "br-*" ip daddr ${piholeAddress} tcp dport 53 accept
    iifname "br-*" ip daddr ${sonicHost} tcp dport ${toString sonicPort} accept
  '';

  services = {
    pihole-ftl = {
      enable = true;
      settings = {
        dns = {
          listeningMode = "NONE";
          upstreams = [
            "8.8.8.8"
            "8.8.4.4"
          ];
        };
        misc.dnsmasq_lines = [
          "listen-address=${piholeAddress}"
          "bind-interfaces"
        ];
      };
    };
    pihole-web = {
      enable = true;
      ports = [ "127.0.0.1:${toString piholePort}" ];
    };

    sonic-server = {
      enable = true;
      settings.channel.inet = "${sonicHost}:${toString sonicPort}";
    };

    containerServices.services.archivebox = {
      port = archiveboxPort;
      hosts = [
        "arc.${config.domains.main}"
        "archive.${config.domains.main}"
        "archivebox.${config.domains.main}"
        "arc.${config.networking.hostName}.${config.domains.main}"
        "archive.${config.networking.hostName}.${config.domains.main}"
        "archivebox.${config.networking.hostName}.${config.domains.main}"
      ];
      monitoring.restart.systemdUnit = "${backend}-archivebox.service";
    };
  };

  virtualisation.oci-containers.containers = {
    archivebox = {
      image = "archivebox/archivebox:${archiveboxVersion}";
      autoStart = true;
      environment = {
        ADMIN_USERNAME = "pschmitt";
        ALLOWED_HOSTS = "*";
        CSRF_TRUSTED_ORIGINS = "https://archivebox.brkn.lol";
        PUBLIC_ADD_VIEW = "False";
        PUBLIC_INDEX = "False";
        PUBLIC_SNAPSHOTS = "False";
        SEARCH_BACKEND_ENGINE = "sonic";
        SEARCH_BACKEND_HOST_NAME = "sonic";
      };
      environmentFiles = [ config.sops.templates."compose/archivebox.env".path ];
      networks = [ "archivebox_default" ];
      extraOptions = [ "--add-host=sonic:host-gateway" ];
      ports = [ "127.0.0.1:${toString archiveboxPort}:${toString archiveboxContainerPort}" ];
      volumes = [ "/srv/archivebox/data:/data" ];
    };

    archivebox-scheduler = {
      image = "archivebox/archivebox:${archiveboxVersion}";
      autoStart = true;
      cmd = [
        "schedule"
        "--foreground"
      ];
      environment.TIMEOUT = "120";
      networks = [ "archivebox_default" ];
      # The image's health check asks the web server, which only runs in the
      # other container. This one exits when the scheduler stops.
      extraOptions = [ "--no-healthcheck" ];
      volumes = [ "/srv/archivebox/data:/data" ];
    };
  };
}
