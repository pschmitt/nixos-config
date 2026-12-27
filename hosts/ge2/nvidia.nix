# https://nixos.wiki/wiki/Nvidia
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Loaded by nvidia-load.service instead of systemd-modules-load.
  nvidiaModules = [
    "nvidia"
    "nvidia_modeset"
    "nvidia_drm"
    "nvidia_uvm"
  ];
in
{
  imports = [
    # Uncomment to completely disable the NVIDIA GPU
    # inputs.hardware.nixosModules.common-gpu-nvidia-disable
  ];

  hardware = {
    graphics.enable = true;

    nvidia = {
      # Modesetting is required.
      modesetting.enable = true;

      # Nvidia power management. Experimental, and can cause sleep/suspend to fail.
      powerManagement.enable = false;
      # Fine-grained power management. Turns off GPU when not in use.
      # Experimental and only works on modern Nvidia GPUs (Turing or newer).
      powerManagement.finegrained = false;

      # Use the NVidia open source kernel module (not to be confused with the
      # independent third-party "nouveau" open source driver).
      # Support is limited to the Turing and later architectures. Full list of
      # supported GPUs is at:
      # https://github.com/NVIDIA/open-gpu-kernel-modules#compatible-gpus
      # Only available from driver 515.43.04+
      # Do not disable this unless your GPU is unsupported or if you have a good reason to.
      open = true;

      # Enable the Nvidia settings menu,
      # accessible via `nvidia-settings`.
      nvidiaSettings = true;

      # Optionally, you may need to select the appropriate driver version for your specific GPU.
      # https://github.com/nixos/nixpkgs/blob/master/pkgs/os-specific/linux/nvidia-x11/default.nix
      package = config.boot.kernelPackages.nvidiaPackages.latest;
      # package = config.boot.kernelPackages.nvidiaPackages.production;
      # package = config.boot.kernelPackages.nvidiaPackages.beta;
      # package = config.boot.kernelPackages.nvidiaPackages.vulkan_beta;

      prime = {
        sync.enable = false;

        offload = {
          enable = true;
          enableOffloadCmd = true;
        };

        # Make sure to use the correct Bus ID values for your system!
        intelBusId = "PCI:0:2:0";
        nvidiaBusId = "PCI:1:0:0";
      };
    };

    # XXX Both opts below have been deprecated in favor of
    # hardware.nvidia-container-toolkit.enable:
    # - virtualisation.docker.enableNvidia = true;
    # - virtualisation.containers.cdi.dynamic.nvidia.enable = true;
    nvidia-container-toolkit.enable = true;
  };

  # FIX For gnome apps not opening.
  # GTK 4.22 renamed the "ngl" renderer to "gl" and warns on the old name,
  # falling back to the default renderer instead of honoring the setting.
  environment.sessionVariables = {
    GSK_RENDERER = "gl";
  };

  # Load nvidia driver for Xorg and Wayland
  services.xserver.videoDrivers = [ "nvidia" ];

  # Initialising the RTX A1000 takes about 11 s, and while it runs every
  # other module load waits (firewall, file systems, ...). Loaded by
  # systemd-modules-load or by udev on coldplug, that held up sysinit.target
  # and so the whole boot. The panel is driven by the Intel GPU, so keep
  # both from loading it and load it once the login screen is up.
  # `blacklist` only stops loading by alias; modprobe by name still works.
  boot.blacklistedKernelModules = [ "nvidia" ];
  environment.etc."modules-load.d/nixos.conf".source = lib.mkForce (
    pkgs.writeText "nixos.conf" (
      lib.concatStringsSep "\n" (lib.subtractLists nvidiaModules config.boot.kernelModules) + "\n"
    )
  );
  # Docker's CDI spec needs the loaded driver: generate it right after. Not
  # wanted by a target, which would order it before graphical.target and so
  # before nvidia-load.
  systemd.services.nvidia-container-toolkit-cdi-generator = {
    wantedBy = lib.mkForce [ "nvidia-load.service" ];
    after = [ "nvidia-load.service" ];
  };
  systemd.services.nvidia-load = {
    description = "Load the NVIDIA driver";
    wantedBy = [ "graphical.target" ];
    after = [
      "graphical.target"
      "display-manager.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.kmod}/bin/modprobe -a ${lib.concatStringsSep " " nvidiaModules}";
    };
  };
}
