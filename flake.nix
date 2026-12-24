{
  description = "pschmitt's nix collection";

  inputs = {
    # Nixpkgs
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable"; # unstable by default
    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-master.url = "github:nixos/nixpkgs/master";

    mickey = {
      url = "github:pschmitt/mickey";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Old nixpkgs revisions pinned for legacy tool versions (overlays.old-packages).
    # https://lazamar.co.uk/nix-versions/?channel=nixpkgs-unstable&package=kubectl
    nixpkgs-kubectl-123 = {
      url = "github:NixOS/nixpkgs/611bf8f183e6360c2a215fa70dfd659943a9857f";
      flake = false;
    };
    nixpkgs-terraform-157 = {
      url = "github:NixOS/nixpkgs/4ab8a3de296914f3b631121e9ce3884f1d34e1e5";
      flake = false;
    };

    # nixpp (the Android runtime and guest system manager) and its
    # helpers, built with this flake's Nixpkgs (lib.nixpp.packagesFor), and the
    # phones' guest system builder (lib.nixppSystem).
    termuxpp = {
      url = "github:pschmitt/termuxpp";
      inputs = {
        home-manager.follows = "home-manager";
        nixpkgs.follows = "nixpkgs";
        sops-nix.follows = "sops-nix";
      };
    };

    # Main user's public SSH keys (mainUser.authorizedKeys); `nix flake update
    # github-keys` picks up key changes.
    github-keys = {
      url = "file+https://github.com/pschmitt.keys";
      flake = false;
    };

    # Shared flake plumbing; other inputs follow these to keep flake.lock lean.
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    flake-utils = {
      url = "github:numtide/flake-utils";
      inputs.systems.follows = "systems";
    };
    systems.url = "github:nix-systems/default";

    zsh-diff-so-fancy = {
      url = "github:z-shell/zsh-diff-so-fancy";
      flake = false;
    };

    anika-blue = {
      url = "github:pschmitt/anika-blue";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    bunq-sh = {
      url = "github:pschmitt/bunq-sh";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    codex-ha-bridge = {
      url = "github:pschmitt/codex-ha-bridge";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    browser-daemon = {
      url = "github:pschmitt/browser-daemon";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
        # The live view's vault comes from rbw: the same release as ours.
        rbw.follows = "rbw";
      };
    };

    adbhub = {
      url = "github:pschmitt/adbhub";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    declaroid = {
      url = "github:pschmitt/declaroid";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    tsvtool = {
      url = "github:pschmitt/tsvtool";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Watches what the cloud providers do to the VMs (hosts/fnuc/maoline.nix).
    maoline = {
      url = "github:pschmitt/maoline";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    # Vocalinux dictation (home-manager/gui/vocalinux.nix).
    vocalinux = {
      url = "github:VocaHQ/vocalinux";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # alles.brkn.lol (services/alles.nix): follows the main branch.
    alles = {
      url = "github:pschmitt/alles";
      inputs = {
        # Keep the application's pinned nixpkgs so deployment reuses its Circus-built package.
        flake-utils.follows = "flake-utils";
        pre-commit-hooks.follows = "pre-commit-hooks";
      };
    };

    # postamt.brkn.lol on fnuc (hosts/fnuc/postamt.nix): follows the main branch.
    postamt = {
      url = "github:pschmitt/postamt";
      inputs = {
        # Keep the application's pinned nixpkgs so deployment reuses its Circus-built package.
        flake-utils.follows = "flake-utils";
        pre-commit-hooks.follows = "pre-commit-hooks";
      };
    };

    # Production Stricknani (wolle.anika.blue): follows the main branch.
    stricknani = {
      url = "github:pschmitt/stricknani";
      inputs = {
        # Keep the application's pinned nixpkgs so deployment reuses its tested CI package.
        flake-utils.follows = "flake-utils";
        pre-commit-hooks.follows = "pre-commit-hooks";
      };
    };

    tagesschau = {
      url = "github:pschmitt/tagesschau";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    monarch = {
      url = "github:pschmitt/monarch";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # `...` -> ../.. in zsh (Home Manager and the servers' NixOS-level zsh);
    # follows main, flake.lock pins the revision.
    zsh-manydots-magic = {
      url = "github:knu/zsh-manydots-magic";
      flake = false;
    };

    teams-auth-source = {
      url = "github:pschmitt/homeassistant-msteams";
      flake = false;
    };

    teams-live = {
      url = "github:pschmitt/teams-live";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
        browser-daemon.follows = "browser-daemon";
        teams-auth-source.follows = "teams-auth-source";
      };
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-images = {
      url = "github:nix-community/nixos-images";
      # Deliberately not following our nixpkgs: it pins its own
      # nixos-unstable/nixos-stable and composes its kexec-installer module
      # against that specific pin.
    };

    noctalia = {
      url = "github:noctalia-dev/noctalia/v5.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    luciole = {
      url = "github:noctalia-dev/luciole";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    noctalia-plugins = {
      url = "github:pschmitt/noctalia-plugins";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.noctalia.follows = "noctalia";
    };

    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs = {
        flake-parts.follows = "flake-parts";
        systems.follows = "systems";
      };
    };

    fenix = {
      url = "github:nix-community/fenix/monthly";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    falcon-sensor = {
      url = "github:benley/falcon-sensor-nixos";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    ghostty = {
      url = "github:ghostty-org/ghostty";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
        systems.follows = "systems";
      };
    };

    hardware.url = "github:nixos/nixos-hardware";

    firefox-addons = {
      url = "gitlab:rycee/nur-expressions?dir=pkgs/firefox-addons";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      # url = "github:nix-community/home-manager/release-23.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Only its NixOS module is used (services/ai-memory.nix); the package
    # comes from llm-agents.
    ai-memory = {
      url = "github:akitaonrails/ai-memory";
      flake = false;
    };

    zsh-completions = {
      url = "github:zsh-users/zsh-completions";
      flake = false;
    };

    # jq modules (~/.config/jq/{colors,plib}, `jq -L ~/.config/jq`)
    colors-jq = {
      url = "github:pschmitt/colors.jq";
      flake = false;
    };

    plib-jq = {
      url = "github:pschmitt/plib.jq";
      flake = false;
    };

    hermes-agent = {
      url = "github:NousResearch/hermes-agent";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
        flake-parts.follows = "flake-parts";
      };
    };

    nixos-config-private = {
      url = "github:pschmitt/nixos-config-private";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        pre-commit-hooks.follows = "pre-commit-hooks";
        # hrworks (its CLI uses browser-daemon-client) would otherwise lock a
        # second browser-daemon, and with it a second rbw, crane and flake-utils.
        hrworks.inputs.browser-daemon.follows = "browser-daemon";
        nixbot.follows = "nixbot";
      };
    };

    # Local integrations live in circus-extras.
    circus = {
      url = "github:manic-systems/circus/874589852987aa44b95c4586dc28482f142579fe";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    circus-extras = {
      url = "github:pschmitt/circus-extras";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Self-hosted Nix CI (rofl-14, configured in the private repo): our fork
    # of Mic92/nixbot with the changes we run (remote evaluation hooks,
    # builders page, ...), meant to go upstream piece by piece.
    nixbot = {
      url = "github:pschmitt/nixbot";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.treefmt-nix.inputs.nixpkgs.follows = "nixpkgs";
    };

    hypr-rdp = {
      url = "github:MuNeNiCK/hypr-rdp";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Held at the last rev before the managers/ namespace refactor (#1317
    # pulled it in): hypr-dynamic-cursors does not build against it yet.
    # Unpin once VirtCode/hypr-dynamic-cursors has caught up.
    hyprland.url = "github:hyprwm/Hyprland/fe1b3ca5803e0a393ef05638a81f6d7716f2cc1a";
    hyprgrass = {
      # Held with hyprland (see above): newer revs need the refactored headers.
      url = "github:horriblename/hyprgrass/ea826d73c1c3e00e8332e11d90da10afbecdefbb";
      inputs.hyprland.follows = "hyprland";
    };
    hypr-dynamic-cursors = {
      # Held with hyprland (see above): newer revs need the refactored headers.
      url = "github:VirtCode/hypr-dynamic-cursors/9b189bbd01a1ba08be734d49371aea8e7288dd48";
      inputs = {
        hyprland.follows = "hyprland";
        nixpkgs.follows = "hyprland/nixpkgs";
      };
    };
    grim-hyprland = {
      url = "github:eriedaberrie/grim-hyprland";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    vpn-confinement.url = "github:Maroka-chan/VPN-Confinement";

    jcalapi = {
      url = "github:pschmitt/jcalapi";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    jellysync = {
      url = "github:pschmitt/jellysync";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    tmux-agentbar = {
      url = "github:pschmitt/tmux-agentbar";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    tmux-harness = {
      url = "github:pschmitt/tmux-harness";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    rworker = {
      url = "github:pschmitt/rworker";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    console = {
      url = "github:pschmitt/console";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
    };

    luks-ssh-unlock = {
      url = "github:pschmitt/luks-ssh-unlock";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
        # Its console-core reads /etc/console/config.toml, written for this
        # console: build it from the same commit.
        console.follows = "console";
      };
    };

    rbw = {
      # main: its pinned browser packages are those of the last release.
      url = "github:pschmitt/rbw";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
      };
    };

    # Screenshots, recording, OCR and QR for Wayland (Print key).
    screepy = {
      url = "github:erencanucarr/screepy";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    tmux-slay = {
      url = "github:pschmitt/tmux-slay";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    tmux-xpanes = {
      url = "github:greymd/tmux-xpanes";
      flake = false;
    };

    luks-mount = {
      url = "github:pschmitt/luks-mount.sh";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    ldifj = {
      url = "github:pschmitt/ldifj";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    nixvim = {
      url = "github:nix-community/nixvim";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        systems.follows = "systems";
      };
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-needsreboot = {
      # The bash version that actually works
      url = "git+https://codeberg.org/Mynacol/nixos-needsreboot.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-raspberrypi = {
      url = "github:nvmd/nixos-raspberrypi/main";
      # NOTE Caching is nice, maybe don't override nixpkgs here
      # inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-openclaw = {
      url = "github:openclaw/nix-openclaw";
      inputs = {
        home-manager.follows = "home-manager";
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    printlabel = {
      url = "github:pschmitt/printlabel";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };
    # the myl family
    myl = {
      url = "github:pschmitt/myl";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    myl-discovery = {
      url = "github:pschmitt/myl-discovery";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    nbx = {
      url = "github:pschmitt/nbx";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    obs-cli = {
      url = "github:pschmitt/obs-cli";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    poor-tools = {
      url = "github:pschmitt/poor-tools";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
        pre-commit-hooks.follows = "pre-commit-hooks";
      };
    };

    ruamel-fmt = {
      url = "github:pschmitt/ruamel-fmt";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    pschmitt-dev = {
      url = "github:pschmitt/pschmitt.dev";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sendmyl = {
      url = "github:pschmitt/sendmyl";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    shelly-ble-rpc = {
      url = "github:pschmitt/shelly-ble-rpc";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    slack-react = {
      url = "github:pschmitt/slack-react";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    tdc = {
      url = "github:pschmitt/tdc";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    srvos = {
      url = "github:nix-community/srvos";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    update-systemd-resolved = {
      url = "github:jonathanio/update-systemd-resolved";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-parts.follows = "flake-parts";
      };
    };

    vodafone-station-cli = {
      url = "github:pschmitt/vodafone-station-cli";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.follows = "flake-utils";
      };
    };

    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
      };
    };
  };

  outputs =
    {
      nixpkgs,
      self,
      ...
    }@inputs:
    let
      inherit (self) outputs;
      forAllSystems = nixpkgs.lib.genAttrs [
        "aarch64-linux"
        "x86_64-linux"
      ];

      # TermuxPP phones: a nixpp guest system (hosts/<name>/system.nix) with
      # its Home Manager configuration (hosts/<name>/home.nix, prompt.nix).
      mkTermuxppSystem = import ./profiles/termuxpp/mk-system.nix { inherit inputs; };
      termuxppHostConfigs = {
        zf10 = { };
        p11 = { };
        mp4 = { };
        px5 = { };
      };

      commonModules = [
        ./modules # custom modules
        inputs.disko.nixosModules.disko
        inputs.sops-nix.nixosModules.sops
        ./modules/syncthing/sops.nix
        inputs.nixos-config-private.nixosModules.default
      ];

      mkHost =
        hostname:
        {
          system,
          deviceType,
          homeManager ? false,
          hostModule ? ./hosts/${hostname},
          extraModules ? [ ],
        }:
        let
          isServer = deviceType == "server";
        in
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit inputs outputs hostname;
            # Public modules the private flake input may import.
            publicModules = self.nixosModules;
          };
          modules =
            commonModules
            ++ extraModules
            ++ [
              hostModule
              {
                hardware.type = deviceType;
                networking.hostName = nixpkgs.lib.mkDefault hostname;
              }
            ]
            ++ nixpkgs.lib.optionals homeManager [
              ./home-manager
            ]
            ++ nixpkgs.lib.optionals isServer [
              # srvos' terminfo set, unless the host installs all terminfo anyway:
              # both would add ghostty's, and system-path warns about the collision.
              (
                {
                  config,
                  lib,
                  pkgs,
                  ...
                }@args:
                {
                  environment.systemPackages =
                    lib.mkIf (!config.environment.enableAllTerminfo)
                      (import "${inputs.srvos}/nixos/mixins/terminfo.nix" (args // { inherit pkgs; }))
                      .environment.systemPackages;
                }
              )
            ];
        };

      mkIso =
        modules:
        nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = {
            inherit inputs outputs;
          };
          modules = modules ++ [ { hardware.type = "installation-media"; } ];
        };
      minimalIsoModules = [
        "${nixpkgs}/nixos/modules/installer/cd-dvd/channel.nix"
        "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
        ./modules
      ];
      privateIsoFlakeModule = inputs.nixos-config-private.nixosModules.iso-private;
      privateIsoHostModule = ./hosts/iso-private;
      privateIsoModules =
        extraModules: [ privateIsoHostModule ] ++ extraModules ++ [ privateIsoFlakeModule ];
      # The CI packages output uses plain legacyPackages, where unfree
      # packages (or wrappers around one, like falcon-sensor-wiit)
      # refuse to evaluate; take those from an unfree-enabled set.
      # Decided from meta.available, which never forces a derivation
      # (forcing drvPath would run every package's IFD).
      inherit (nixpkgs) lib;
      unfreePackages =
        system:
        import ./pkgs {
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
          inherit inputs;
        };
      unavailable =
        pkg:
        let
          result = builtins.tryEval (
            !(pkg.meta.available or true) || !(pkg.unwrapped.meta.available or true)
          );
        in
        result.success && result.value;
      ciPackages =
        system:
        let
          unfree = unfreePackages system;
        in
        lib.mapAttrs (
          name: pkg: if unavailable pkg then unfree.${name} or pkg else pkg
        ) self.packages.${system};
      buildable =
        system: name: pkg:
        let
          result = builtins.tryEval (
            lib.isDerivation pkg
            # Re-exported input; its own repository owns the CI build.
            && name != "browser-daemon"
            && (
              if pkg ? passthru.ciBuildSystems then
                lib.elem system pkg.passthru.ciBuildSystems
              else
                lib.meta.availableOn (lib.systems.elaborate system) pkg
            )
          );
        in
        # Keep packages whose check fails to evaluate: Circus then
        # reports them as failed evaluations instead of silently
        # dropping them from the build.
        !result.success || result.value;
      # Which Circus jobset of nixos-config evaluates a host: cloud VMs, assets
      # (installer ISOs, the OpenStack worker images, the work sensor VM),
      # workstations or homelab.
      hostJobset =
        name:
        if
          lib.any (prefix: lib.hasPrefix prefix name) [
            "rofl-"
            "oci-"
          ]
        then
          "cloud"
        else if
          lib.elem name [
            "ge2"
            "gk4"
            "x13"
          ]
        then
          "workstations"
        else if
          lib.any (prefix: lib.hasPrefix prefix name) [
            "iso"
            "rworker"
          ]
          || name == "falcon-sensor-vm"
        then
          "assets"
        else
          "homelab";
      isAndroidPackage =
        name:
        lib.any (prefix: lib.hasPrefix prefix name) [
          "termuxpp-"
          "nixpp-"
          "tpp-"
        ]
        || lib.hasSuffix "-termux" name;
      hostsOf = jobset: lib.filterAttrs (name: _: hostJobset name == jobset) self.circusJobs.hosts;
      # Circus jobs: every host
      # system and ISO image of the given systems, supported custom packages and
      # the flake checks.
      ciJobs = systems: {
        hosts = lib.mapAttrs (_: host: host.config.system.build.toplevel) (
          lib.filterAttrs (
            _: host: lib.elem host.pkgs.stdenv.hostPlatform.system systems
          ) self.nixosConfigurations
        );
        packages = lib.genAttrs systems (system: lib.filterAttrs (buildable system) (ciPackages system));
        checks = lib.genAttrs systems (
          system:
          self.checks.${system}
          // lib.optionalAttrs (system == "x86_64-linux") {
            # Check the device from inside the Nix sandbox on the KVM pool.
            kvm-smoke =
              let
                pkgs = nixpkgs.legacyPackages.${system};
              in
              pkgs.runCommand "circus-kvm-smoke"
                {
                  nativeBuildInputs = [ pkgs.python3 ];
                  requiredSystemFeatures = [ "kvm" ];
                }
                ''
                  python3 - <<'PYTHON'
                  import fcntl
                  import os

                  with open("/dev/kvm", "r+b", buffering=0) as kvm:
                      vm = fcntl.ioctl(kvm, 0xAE01, 0)  # KVM_CREATE_VM
                      os.close(vm)
                  PYTHON
                  touch "$out"
                '';
          }
        );
        images =
          lib.genAttrs [
            "iso"
            "iso-graphical"
            "iso-legacy"
            "iso-private"
            "iso-private-legacy"
          ] (host: self.nixosConfigurations.${host}.config.system.build.isoImage)
          // {
            rworker = self.nixosConfigurations.rworker.config.image.repart.image;
            rworker-browser-daemon = self.nixosConfigurations.rworker-browser-daemon.config.image.repart.image;
            rworker-circus = self.nixosConfigurations.rworker-circus.config.image.repart.image;
            rworker-circus-qemu = self.nixosConfigurations.rworker-circus-qemu.config.image.repart.image;
          };
      };
    in
    {
      # The phones' systems, with their Home Manager configuration
      # (`.config.home-manager.configuration`); `nixpp upgrade` builds
      # `termuxppConfigurations.<host>.system`.
      termuxppConfigurations = nixpkgs.lib.mapAttrs mkTermuxppSystem termuxppHostConfigs;

      # The Android devices' declaroid configs (android/<device>.nix and the
      # shared modules under android/imports), evaluated like hosts; Home
      # Manager installs them for `declaroid apply`
      # (home-manager/devel/android.nix).
      declaroidConfigurations =
        nixpkgs.lib.genAttrs
          [
            "mp4"
            "p11"
            "px5"
            "rofl-droid-02"
            "wd3"
            "zf10"
          ]
          (
            name:
            inputs.declaroid.lib.declaroidConfiguration {
              pkgs = nixpkgs.legacyPackages.x86_64-linux;
              inherit name;
              modules = [
                ./android/${name}.nix
                # `declaroid lock` writes it back to the checkout
                # (programs.declaroid.source).
                { lockFile = ./android/${name}.lock.json; }
              ];
            }
          );

      # Your custom packages
      # Accessible through 'nix build', 'nix shell', etc
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          customPackages = import ./pkgs { inherit pkgs inputs; };
        in
        customPackages
        // {
          # The private `nixpp setup` config of a TermuxPP bootstrap zip.
          termuxpp-setup-conf = inputs.termuxpp.lib.nixppSetupConfig pkgs (
            import ./profiles/termuxpp/setup-values.nix {
              inherit (pkgs) lib;
              inherit inputs;
            }
          );
        }
        // nixpkgs.lib.optionalAttrs (system == "aarch64-linux") (
          nixpkgs.lib.mapAttrs' (
            host: guest: nixpkgs.lib.nameValuePair "termuxpp-system-${host}" guest.system
          ) self.termuxppConfigurations
        )
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          # Every APK the android/*.lock.json files pin (`declaroid lock`), as
          # one directory that `declaroid apply` installs from. Built by
          # Circus, so hosts substitute it instead of each fetching the APKs.
          android-apks = inputs.declaroid.lib.mkBundle pkgs {
            name = "android-apks";
            lockFiles = map (f: ./android + "/${f}") (
              builtins.filter (nixpkgs.lib.hasSuffix ".lock.json") (
                builtins.attrNames (builtins.readDir ./android)
              )
            );
          };
        }
      );

      # below is to make "nix fmt" work
      formatter = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        pkgs.nixfmt
      );

      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          privateSkills = "${inputs.nixos-config-private}/hm/skills";
          upstreamSkills = import ./home-manager/devel/upstream-skills.nix {
            androidSkills = self.packages.${system}.android-skills;
            inherit (pkgs) fetchFromGitHub;
            inherit (self.packages.${system}) todoist-cli;
            inherit (inputs.llm-agents.packages.${system}) terminal-browser;
          };
          cksSkills = "${
            inputs.nixos-config-private.inputs.agent-skills.packages.${system}.default
          }/share/skills/cks-agent-skills";
          # The `skills` check below, for the pre-commit hook: lints this
          # repo's skills in the working tree. The private skills (the
          # checkout in PRIVATE_CONFIG_DIR, else the pinned input) and the
          # CKS and upstream ones only resolve names and links.
          skillsLintHook = pkgs.writeShellApplication {
            name = "skills-lint-hook";
            runtimeInputs = [
              self.packages.${system}.skills-ref
              self.packages.${system}.skills-lint
            ];
            text = ''
              for dir in home-manager/devel/skills/*/; do
                agentskills validate "$dir"
              done
              external=()
              for dir in ${nixpkgs.lib.concatMapStringsSep " " (path: "${path}/*/") upstreamSkills}; do
                external+=(--external "$(basename "$dir")")
              done
              skills-lint \
                --context ${cksSkills} \
                --context "''${PRIVATE_CONFIG_DIR:-${inputs.nixos-config-private}}/hm/skills" \
                "''${external[@]}" \
                home-manager/devel/skills
            '';
          };
        in
        {
          # Every skill of this repo and the private one follows the Agent
          # Skills spec (frontmatter, name equals folder name) and passes
          # skills-lint (length, links, references, skill names). Both trees
          # are deployed side by side, so they are linted together. The CKS
          # skills only resolve names, and so do the upstream ones (the names
          # come from home-manager/devel/upstream-skills.nix).
          skills =
            let
              mergedSkills = pkgs.symlinkJoin {
                name = "resulting-skills-tree";
                paths = [
                  ./home-manager/devel/skills
                  privateSkills
                ];
              };
            in
            pkgs.runCommand "validate-skills"
              {
                nativeBuildInputs = [
                  self.packages.${system}.skills-ref
                  self.packages.${system}.skills-lint
                ];
              }
              ''
                for dir in ${mergedSkills}/*/; do
                  agentskills validate "$dir"
                done
                external=()
                for dir in ${nixpkgs.lib.concatMapStringsSep " " (path: "${path}/*/") upstreamSkills}; do
                  external+=(--external "$(basename "$dir")")
                done
                skills-lint \
                  --context ${cksSkills} \
                  "''${external[@]}" \
                  ${./home-manager/devel/skills} ${privateSkills}
                touch $out
              '';

          pre-commit-check = inputs.pre-commit-hooks.lib.${system}.run {
            src = ./.;
            hooks = {
              nixfmt.enable = true;
              statix.enable = true;
              # Secret scanner (entropy + patterns, plus a repo-specific rule for
              # hardcoded shell credentials). Config + allowlist in .gitleaks.toml.
              gitleaks = {
                enable = true;
                name = "gitleaks";
                language = "system";
                pass_filenames = false;
                entry = "${pkgs.gitleaks}/bin/gitleaks git --staged --redact --no-banner --config .gitleaks.toml";
              };
              # Same lint as the `skills` check (Agent Skills spec + skills-lint)
              skills-lint = {
                enable = true;
                name = "skills-lint";
                language = "system";
                pass_filenames = false;
                files = "^home-manager/devel/skills/";
                entry = "${skillsLintHook}/bin/skills-lint-hook";
              };
            };
          };
        }
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          # Boots the nixbot worker image and checks its encrypted disk.
          rworker-boot = self.nixosConfigurations.rworker.config.system.build.bootTest;

          # Every device's declaroid config evaluates (types, conflicts) and
          # renders.
          declaroid-configs = pkgs.linkFarm "declaroid-configs" (
            nixpkgs.lib.mapAttrsToList (name: configuration: {
              name = "${name}.yaml";
              path = configuration.config.build.yaml;
            }) self.declaroidConfigurations
          );
        }
      );

      # The Circus publisher discovers these effects through nbo.
      herculesCI.onPush.publish.outputs.effects = inputs.nixos-config-private.lib.ciEffects {
        flake = self;
      };

      # Circus builds both architectures and dispatches native ARM jobs to
      # ephemeral agents on GitHub Actions.
      circusJobs = ciJobs [
        "x86_64-linux"
        "aarch64-linux"
      ];

      # The Circus jobsets of nixos-config split circusJobs, so that no single
      # evaluation grows near the evaluator's memory limit. Circus uses one
      # memory_limit_mb as the evix worker's recycle threshold and its hard data
      # limit, so the worker never recycles before a large attribute late in a
      # long run hits the limit, and Nix aborts (2026-12-01/02).
      circusHomelabJobs = {
        hosts = hostsOf "homelab";
        packages = builtins.removeAttrs self.circusJobs.packages [ "aarch64-linux" ];
        inherit (self.circusJobs) checks;
      };
      circusCloudJobs.hosts = hostsOf "cloud";
      circusAssetsJobs = {
        hosts = hostsOf "assets";
        inherit (self.circusJobs) images;
        inherit (self.packages.x86_64-linux) android-apks;
      };
      circusWorkstationsJobs.hosts = hostsOf "workstations";
      # The phones' TermuxPP systems and their Termux-side packages.
      circusAndroidJobs = lib.filterAttrs (
        name: _: isAndroidPackage name
      ) self.circusJobs.packages.aarch64-linux;
      circusAarch64Jobs = lib.filterAttrs (
        name: _: !isAndroidPackage name
      ) self.circusJobs.packages.aarch64-linux;

      # Devshell for bootstrapping
      # Accessible through 'nix develop' or 'nix-shell' (legacy)
      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          checks = self.checks.${system};
        in
        import ./shell.nix { inherit pkgs checks; }
      );

      # Your custom packages and modifications, exported as overlays
      overlays = import ./overlays { inherit inputs; };

      # Public service modules, also handed to nixos-config-private as the
      # `publicModules` specialArg.
      nixosModules = {
        am-i-mullvad = ./profiles/features/network/snek/am-i-mullvad.nix;
        browser-daemon = ./modules/browser-daemon.nix;
        harmonia = ./services/harmonia.nix;
        http = ./services/http;
        nfs-client = ./services/nfs/nfs-client.nix;
        sshfs = ./modules/sshfs.nix;
      };

      # Reusable home-manager modules you might want to export
      # These are usually stuff you would upstream into home-manager
      homeManagerModules = import ./modules/home-manager;

      # NixOS configuration entrypoint
      # Available through 'nixos-rebuild --flake .#your-hostname'
      nixosConfigurations =
        (
          let
            consoleModule = inputs.nixos-config-private.nixosModules.console;
            hostConfigs = {
              # laptops
              ge2 = {
                system = "x86_64-linux";
                deviceType = "laptop";
                homeManager = true;
                extraModules = [ consoleModule ];
              };
              falcon-sensor-vm = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              gk4 = {
                system = "x86_64-linux";
                deviceType = "laptop";
                homeManager = true;
                extraModules = [ consoleModule ];
              };
              x13 = {
                system = "x86_64-linux";
                deviceType = "laptop";
                homeManager = true;
                extraModules = [ consoleModule ];
              };

              # servers
              lrz = {
                system = "x86_64-linux";
                deviceType = "server";
                homeManager = true;
                extraModules = [ consoleModule ];
              };
              fnuc = {
                system = "x86_64-linux";
                deviceType = "server";
                homeManager = true;
                extraModules = [ consoleModule ];
                hostModule = ./hosts/fnuc;
              };
              rofl-10 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-11 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-12 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-13 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-14 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-15 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-16 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-wiit-01 = {
                system = "x86_64-linux";
                deviceType = "server";
                homeManager = true;
              };
              rofl-droid-01 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              rofl-droid-02 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              edif-01 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              edif-02 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              edif-03 = {
                system = "x86_64-linux";
                deviceType = "server";
              };
              oci-03 = {
                system = "aarch64-linux";
                deviceType = "server";
              };
              oci-01 = {
                system = "aarch64-linux";
                deviceType = "server";
              };

              # Raspberry Pis
              pica4 = {
                system = "aarch64-linux";
                deviceType = "rpi";
                extraModules = [ "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix" ];
              };
              # RPi Zero W — ARMv6 (BCM2835), camera + ustreamer only
              picaz = {
                system = "armv6l-linux";
                deviceType = "rpi";
                extraModules = [ "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-raspberrypi.nix" ];
              };
            };
          in
          nixpkgs.lib.mapAttrs mkHost hostConfigs
        )
        // {
          # installation media
          iso = mkIso (minimalIsoModules ++ [ ./hosts/iso ]);
          iso-graphical = mkIso [
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-graphical-gnome.nix"
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-graphical-calamares.nix"
            ./modules
            ./hosts/iso
          ];
          iso-private = mkIso (minimalIsoModules ++ privateIsoModules [ ]);
          iso-private-netboot = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = {
              inherit inputs outputs;
            };
            modules = [
              "${nixpkgs}/nixos/modules/installer/netboot/netboot-minimal.nix"
              ./modules
              ./hosts/iso-private/networking.nix
              ./hosts/iso-private/packages.nix
              ./hosts/iso-private/quiet-boot.nix
              ./hosts/iso-private/ssh.nix
              privateIsoFlakeModule
              {
                hardware.type = "installation-media";
                system.stateVersion = "26.11";
              }
            ];
          };

          # Disposable nixbot build worker (OpenStack image). Not a mkHost
          # host: no sops, no private modules, no profiles/base.
          rworker = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = {
              inherit inputs outputs;
              browserWorker = false;
            };
            modules = [
              ./modules
              ./hosts/rworker
              { hardware.type = "server"; }
            ];
          };

          # Pool rworker for Circus CI: the build image plus a circus-agent.
          rworker-circus = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = {
              inherit inputs outputs;
              browserWorker = false;
            };
            modules = [
              ./modules
              ./hosts/rworker-circus
              { hardware.type = "server"; }
            ];
          };

          # Single-slot x86_64 image for trusted ARM overflow builds. The
          # agent advertises only aarch64-linux and the image enables binfmt.
          rworker-circus-qemu = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = {
              inherit inputs outputs;
              browserWorker = false;
            };
            modules = [
              ./modules
              ./hosts/rworker-circus-qemu
              { hardware.type = "server"; }
            ];
          };

          rworker-browser-daemon = nixpkgs.lib.nixosSystem {
            system = "x86_64-linux";
            specialArgs = {
              inherit inputs outputs;
              browserWorker = true;
            };
            modules = [
              ./modules
              ./hosts/rworker-browser-daemon
              { hardware.type = "server"; }
            ];
          };

          # legacy ISO images (no EFI, BIOS only!)
          iso-legacy = mkIso (
            minimalIsoModules
            ++ [
              ./hosts/iso
              ./workarounds/no-efi.nix
            ]
          );
          iso-private-legacy = mkIso (minimalIsoModules ++ privateIsoModules [ ./workarounds/no-efi.nix ]);
        };
    };

  nixConfig = {
    # fallback = true;
    extra-substituters = [
      "https://nixos-raspberrypi.cachix.org"
      "https://cache.numtide.com"
    ];
    extra-trusted-public-keys = [
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    ];
  };
}
