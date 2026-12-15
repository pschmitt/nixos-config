{
  imports = [
    ../../services/healthchecks.nix
    ../../services/http/home-assistant.nix
    ../../services/http/adbhub.nix
    ../../services/http/maoline.nix
    ../../services/http/print-scan.nix
    ../../services/stalwart.nix
    ../../services/turris-ssh-tunnel.nix

    ./bulwark.nix
    ./ha-ingress.nix
    ./http-static.nix
    ./kanidm.nix
    ./mail-autoconfig.nix
    ./nginx-public.nix
    ./restic.nix
  ];
}
