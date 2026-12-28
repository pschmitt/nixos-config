# Systems that are images rather than hosts: installation media and the
# disposable build workers. Circus evaluates them in its assets jobset.
{
  inputs,
  outputs,
  nixpkgs,
}:
let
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
    ../modules
  ];
  privateIsoFlakeModule = inputs.nixos-config-private.nixosModules.iso-private;
  privateIsoHostModule = ./iso-private;
  privateIsoModules =
    extraModules: [ privateIsoHostModule ] ++ extraModules ++ [ privateIsoFlakeModule ];

  # Create an MBR-only ISO (overrides installation-cd-base.nix).
  noEfiModule =
    { lib, ... }:
    {
      isoImage.makeEfiBootable = lib.mkForce false;
      isoImage.makeUsbBootable = lib.mkForce false;
    };

  # A worker image has no sops, no private modules and no profiles/base.
  mkWorker =
    { hostModule, browserWorker }:
    nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {
        inherit inputs outputs browserWorker;
      };
      modules = [
        ../modules
        hostModule
        { hardware.type = "server"; }
      ];
    };
in
{
  # installation media
  iso = mkIso (minimalIsoModules ++ [ ./iso ]);
  iso-graphical = mkIso [
    "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-graphical-gnome.nix"
    "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-graphical-calamares.nix"
    ../modules
    ./iso
  ];
  iso-private = mkIso (minimalIsoModules ++ privateIsoModules [ ]);
  iso-private-netboot = nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = {
      inherit inputs outputs;
    };
    modules = [
      "${nixpkgs}/nixos/modules/installer/netboot/netboot-minimal.nix"
      ../modules
      ./iso-private/networking.nix
      ./iso-private/packages.nix
      ./iso-private/quiet-boot.nix
      ./iso-private/ssh.nix
      privateIsoFlakeModule
      {
        hardware.type = "installation-media";
        system.stateVersion = "26.11";
      }
    ];
  };

  # Disposable nixbot build worker (OpenStack image). Not a mkHost
  # host: no sops, no private modules, no profiles/base.
  rworker = mkWorker {
    hostModule = ./rworker;
    browserWorker = false;
  };

  # Pool rworker for Circus CI: the build image plus a circus-agent.
  rworker-circus = mkWorker {
    hostModule = ./rworker-circus;
    browserWorker = false;
  };

  # Single-slot x86_64 image for trusted ARM overflow builds. The
  # agent advertises only aarch64-linux and the image enables binfmt.
  rworker-circus-qemu = mkWorker {
    hostModule = ./rworker-circus-qemu;
    browserWorker = false;
  };

  rworker-browser-daemon = mkWorker {
    hostModule = ./rworker-browser-daemon;
    browserWorker = true;
  };

  # legacy ISO images (no EFI, BIOS only!)
  iso-legacy = mkIso (
    minimalIsoModules
    ++ [
      ./iso
      noEfiModule
    ]
  );
  iso-private-legacy = mkIso (minimalIsoModules ++ privateIsoModules [ noEfiModule ]);
}
