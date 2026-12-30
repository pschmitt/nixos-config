{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # The stock integrations scan the full index (~2s per miss). The /bin-only
  # one is enough for the command-not-found handler; nix-locate keeps the full one.
  commandNotFoundInit = "source ${
    inputs.nix-index-database.packages.${pkgs.stdenv.hostPlatform.system}.nix-index-with-small-db
  }/etc/profile.d/command-not-found.sh";
in
{
  imports = [
    inputs.nix-index-database.nixosModules.nix-index
    ./nix/orphan-reaper.nix
    ./nix/secrets.nix
    ./nix/overlays.nix
  ];

  boot.binfmt.emulatedSystems =
    if pkgs.stdenv.hostPlatform.system != "aarch64-linux" then
      [
        "aarch64-linux"
        "armv6l-linux"
        "i686-linux"
      ]
    else
      [ ];

  # armv6l bootstrap in nixpkgs targets armv6kz (RPi platform gcc arch).
  # binfmt only auto-adds gccarch-armv6; declare armv6kz explicitly so that
  # x86_64 build hosts can build RPi Zero W SD images.
  nix.settings.system-features = lib.optionals (pkgs.stdenv.hostPlatform.system != "aarch64-linux") [
    "gccarch-armv6kz"
  ];

  nix = {
    # GitHub access token
    extraOptions = ''
      !include ${config.sops.templates.nix-access-token-github.path}
    '';

    # No registry or nix-path entries beyond the NixOS defaults (nixpkgs only,
    # from nixpkgs.flake.source). Every entry puts that input's source in every
    # system closure and in the drv closure Circus ships to its native workers:
    # all flake inputs came to ~1.7 GiB, about 45 minutes per derivation on a
    # GitHub ARM worker.

    gc = {
      automatic = true;
      dates = lib.mkDefault "weekly";
      persistent = true;
      options = "--delete-older-than 10d";
    };

    settings = {
      # Enable flakes and new 'nix' command
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      # Deduplicate and optimize nix store
      auto-optimise-store = true;

      trusted-users = [
        "root"
        "@wheel"
      ];

      # Download small derivations (units, activation scripts, /etc) as well.
      # nixpkgs marks them as quicker to build than to fetch, but a host that
      # offloads sends each to a build node, and hung there for minutes.
      always-allow-substitutes = true;

      # Fallback quickly if substituters are not available.
      connect-timeout = 5;

      extra-substituters = [
        # NOTE cache.nixos.org is enabled by default, adding it here only
        # duplicates it
        # "https://cache.nixos.org"
        "https://hyprland.cachix.org"
        "https://nix-community.cachix.org"
        "https://pschmitt-nixos-config.cachix.org"
        "https://cache.numtide.com"

        # "https://nix-cache.brkn.lol"
      ]
      ++ config.nixHost.extraSubstituters;

      # private caches
      netrc-file = config.sops.templates.nix-cache-netrc.path;

      trusted-public-keys = [
        # NOTE cache.nixos.org is enabled by default, adding it here only
        # duplicates it
        # "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "hyprland.cachix.org-1:a7pgxzMz7+chwVL3/pzj6jIBMioiJM7ypFP8PwtkuGc="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "pschmitt-nixos-config.cachix.org-1:cE7rK+O+QCIEewMOOk3C7JYOhSXxqgLzNpm+tdSMkMk="
        # "nix-cache.brkn.lol:k/zdgSv+6lcJ/9DRILjA7H18eIlFSA0OwzyqqXEwySM="
      ]
      ++ import ./nix-cache-keys.nix;
    };

    # Keep builds non-interactive without starving rebuilds on busy systems.
    daemonCPUSchedPolicy = lib.mkDefault "batch";
    daemonIOSchedClass = lib.mkDefault "idle";
    daemonIOSchedPriority = lib.mkDefault 7;
  };

  programs = {
    nh = {
      enable = true;
      # Only hosts with system.nixosConfigSymlink actually have /etc/nixos
      # (a symlink into the devel checkout); everything else builds straight
      # from GitHub, same as system.autoUpgrade.
      flake =
        if config.system.nixosConfigSymlink.enable then "/etc/nixos" else "github:pschmitt/nixos-config";
    };

    nix-ld = {
      enable = true;
      # libraries = [];
    };

    command-not-found.enable = false;

    nix-index = {
      enableBashIntegration = false;
      enableZshIntegration = false;
    };
    bash.interactiveShellInit = commandNotFoundInit;
    zsh.interactiveShellInit = commandNotFoundInit;
  };

  # Do not use /tmp (50% RAM tmpfs) for builds
  systemd.services.nix-daemon.environment.TMPDIR = "/nix/tmp";
  # Create /nix/tmp and clean it up every 48 hours (2 days)
  systemd.tmpfiles.rules = [ "d /nix/tmp 0755 root root 2d" ];

  environment.systemPackages = with pkgs; [
    # inputs.attic.packages.${system}.default
    inputs.nixos-needsreboot.packages.${pkgs.stdenv.hostPlatform.system}.default
    nix-prefetch
    nixos-rebuild
    nixos-rebuild-ng
  ];

  # system.stateVersion is set per host in hosts/<host>/default.nix.
  system = {
    activationScripts = lib.mkIf (config.hardware.type != "rpi") {
      nixos-needsreboot = {
        supportsDryActivation = true;
        text = "${
          lib.getExe inputs.nixos-needsreboot.packages.${pkgs.stdenv.hostPlatform.system}.default
        } \"$systemConfig\" || true";
      };
    };
  };
}
