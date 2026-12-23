# Android in a container (https://github.com/remote-android/redroid-doc).
# It shares this host's kernel (binder is built in), so it needs no KVM, which
# the cloud does not offer.
#
# The container is privileged and its adbd hands out root without
# authentication: treat an app in it as root on this host, and keep adb on
# loopback. adb-tunnel.nix brings it to adbhub.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  docker = lib.getExe config.virtualisation.docker.package;
  bootCheck = pkgs.writeShellScript "redroid-boot-check" ''
    [[ "$(${docker} exec redroid getprop sys.boot_completed)" == 1 ]]
  '';
in
{
  virtualisation.oci-containers.containers.redroid = {
    # Not tracked by Renovate: 15 and 16 (250627) do not boot with software
    # rendering here (16: surfaceflinger aborts, "output buffer not gpu
    # writeable"). Also check the upgrade path of /data before a bump.
    # Not the _64only variant: it lacks the 32-bit OMX codecs, and Codec2 needs
    # DMA heaps (CONFIG_DMABUF_HEAPS), so it cannot encode video for scrcpy.
    image = "redroid/redroid:14.0.0-240527";
    privileged = true;
    ports = [ "127.0.0.1:5555:5555" ];
    volumes = [ "/var/lib/redroid/data:/data" ];
    cmd = [
      "androidboot.redroid_width=720"
      "androidboot.redroid_height=1280"
      "androidboot.redroid_dpi=320"
      "androidboot.redroid_fps=30"
      # No GPU: SwiftShader
      "androidboot.redroid_gpu_mode=guest"
      # The kernel has no ashmem
      "androidboot.use_memfd=true"
    ];
  };

  services.monit.checks.redroid = {
    type = "program";
    path = toString bootCheck;
    group = "docker";
    restartUnit = "docker-redroid.service";
    conditions = ''
      if status > 0 for 5 cycles then restart
      if 3 restarts within 30 cycles then alert
    '';
  };
}
