# Home Manager on the TermuxPP phones, the guest system's counterpart of
# home-manager/default.nix on NixOS hosts: the main user's Home Manager
# modules, plus the system facts the home configuration needs.
{
  config,
  hostname,
  inputs,
  lib,
  ...
}:
{
  home-manager = {
    # Import-gating facts go through specialArgs, as on NixOS hosts.
    extraSpecialArgs = {
      inherit inputs hostname;
      guiEnable = false;
      bluetoothEnable = false;
      termuxppEnable = true;
    };

    users.${config.mainUser.username} = {
      imports = [
        ../../home-manager/home.nix
        inputs.nixos-config-private.homeManagerModules.console
        # clouds.yaml from the credsync bundle, like the kubeconfigs.
        inputs.nixos-config-private.homeManagerModules.openstackClouds
        (inputs.nixos-config-private.outPath + "/hm/termuxpp-builders.nix")
        (inputs.nixos-config-private.outPath + "/hm/termuxpp-cache.nix")
        (inputs.nixos-config-private.outPath + "/modules/main-user.nix")
        (../../hosts + "/${hostname}/prompt.nix")
      ];

      # System facts beyond what termuxpp's integration passes down (user,
      # check level, sops file).
      host.sopsFile = config.sops.defaultSopsFile;
      # No NixOS bridge here: the home LAN facts come from the private lib.
      networking.homeLan = inputs.nixos-config-private.lib.network.homeLan;

      # Start Shizuku (self-updates, permission grants) with root after boot;
      # without Shizuku or root the boot script only logs why it gave up.
      nixpp.shizuku.startAtBoot = true;
      sops.age.sshKeyPaths = lib.mkDefault [ "${config.user.home}/.ssh/id_ed25519" ];
    };
  };
}
