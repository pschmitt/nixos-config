{
  imports = [
    ../../services/http/home-assistant.nix
    ../../services/http/adbhub.nix
    ../../services/http/maoline.nix
    ../../services/http/postamt.nix
    ../../services/http/print-scan.nix
    ../../services/http/tmux-harness-web.nix
    ../../services/stalwart.nix
    ../../services/turris-ssh-tunnel.nix

    ./bulwark.nix
    ./lb-backend.nix
    ./http-static.nix
    ./kanidm.nix
    ./mail-autoconfig.nix
    ./nginx-public.nix
    ./restic.nix
  ];
}
