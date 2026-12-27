# Every NixOS host built with `mkHost` (flake.nix); its configuration is in
# hosts/<name>. `jobset` names the Circus jobset that evaluates the host:
# cloud, workstations, homelab or assets.
{
  consoleModule,
  nixpkgs,
  nixpkgs-stable,
}:
{
  # laptops
  ge2 = {
    jobset = "workstations";
    system = "x86_64-linux";
    deviceType = "laptop";
    homeManager = true;
    extraModules = [ consoleModule ];
  };
  falcon-sensor-vm = {
    jobset = "assets";
    system = "x86_64-linux";
    deviceType = "server";
  };
  gk4 = {
    jobset = "workstations";
    system = "x86_64-linux";
    deviceType = "laptop";
    homeManager = true;
    extraModules = [ consoleModule ];
  };
  x13 = {
    jobset = "workstations";
    system = "x86_64-linux";
    deviceType = "laptop";
    homeManager = true;
    extraModules = [ consoleModule ];
  };

  # servers
  lrz = {
    jobset = "homelab";
    system = "x86_64-linux";
    deviceType = "server";
    homeManager = true;
    extraModules = [ consoleModule ];
  };
  fnuc = {
    jobset = "homelab";
    system = "x86_64-linux";
    deviceType = "server";
    homeManager = true;
    extraModules = [ consoleModule ];
  };
  rofl-10 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-11 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-12 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-13 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-14 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-15 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-16 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-wiit-01 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
    homeManager = true;
  };
  rofl-droid-01 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  rofl-droid-02 = {
    jobset = "cloud";
    system = "x86_64-linux";
    deviceType = "server";
  };
  edif-01 = {
    jobset = "homelab";
    system = "x86_64-linux";
    deviceType = "server";
  };
  edif-02 = {
    jobset = "homelab";
    system = "x86_64-linux";
    deviceType = "server";
  };
  edif-03 = {
    jobset = "homelab";
    system = "x86_64-linux";
    deviceType = "server";
  };
  oci-03 = {
    jobset = "cloud";
    system = "aarch64-linux";
    deviceType = "server";
  };
  oci-01 = {
    jobset = "cloud";
    system = "aarch64-linux";
    deviceType = "server";
  };

  # Raspberry Pis
  pica4 = {
    jobset = "homelab";
    system = "aarch64-linux";
    deviceType = "rpi";
    extraModules = [ "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix" ];
  };
  # RPi Zero W — ARMv6 (BCM2835), camera + ustreamer only
  picaz = {
    jobset = "homelab";
    system = "armv6l-linux";
    deviceType = "rpi";
    # nixpkgs unstable removed this ARMv6 module, stable still has it
    extraModules = [ "${nixpkgs-stable}/nixos/modules/installer/sd-card/sd-image-raspberrypi.nix" ];
  };
}
