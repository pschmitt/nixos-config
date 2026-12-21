# EDGE inference guest (dual A100). Not a rofl-style cloud VM: the site's
# network has no inbound path. wiit-edge-002 has a direct uplink now (no
# egress proxy), so the guest joins NetBird; the Rancher route (openstack-vm-
# proxy) stays as a fallback. It is installed on the existing OpenStack guest
# (see tofu/edge-inference in the private repo).
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/virtualisation/openstack-config.nix"
    ../../modules/disko/openstack-luks-btrfs.nix
    ../../profiles/base
    ../../profiles/features/network/netbird.nix
    ../../services/autoupgrade.nix
    # A new NVIDIA driver under the running module leaves the GPUs unusable
    # (CDI fails, vLLM stops) until a reboot: reboot after upgrades, but only
    # once the unlock controller has collected the new initrd baseline.
    ../../services/autoupgrade-reboot.nix
    ../../services/edge-inference.nix
    ../../services/initrd-luks-ssh-unlock.nix
    ../../services/luks-ssh-unlock/push-client.nix
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "edif-01";

  # Non-ephemeral NetBird peer in the wiit-edge group (plus servers, cloud).
  services.netbird.setupKeyName = "wiit-edge";

  # edif-01 and edif-02 share wiit-edge-002's uplink (a vLLM image is
  # ~26 GB): fixed slots three hours apart, no random delay. edif-02 05:00,
  # edif-03 (own site, egress proxy) 03:30.
  system.autoUpgrade = {
    dates = "02:00";
    randomizedDelaySec = "0";
  };

  # The guest boots in BIOS mode. Disko provides a BIOS boot partition and
  # a separate /boot filesystem; install GRUB on the root disk.
  hardware.biosBoot = true;
  boot.loader.grub = {
    # Disko supplies /dev/vda through grub.devices.
    device = lib.mkForce "";
    efiSupport = lib.mkForce false;
    efiInstallAsRemovable = lib.mkForce false;
  };

  # This guest has an ephemeral root disk without a stable by-id symlink.
  # The persistent inference volume is separate and must never be formatted.
  # The shared layout requires an ID even when its device is overridden.
  hardware.disko.openstack.rootDiskId = "unused";
  disko.devices.disk.system.device = lib.mkForce "/dev/vda";
  fileSystems."/" = {
    device = lib.mkForce "/dev/mapper/encrypted";
    fsType = lib.mkForce "btrfs";
    autoResize = lib.mkForce false;
  };
  boot.growPartition = lib.mkForce false;

  # The base profile's container feature defaults to Docker; vLLM runs in
  # podman here (CDI GPU passthrough).
  virtualisation = {
    docker.enable = lib.mkForce false;
    oci-containers.backend = lib.mkForce "podman";
  };

  services.edgeInference = {
    enable = true;
    # Trial of Muse Glimmer 1.5 (dense 30B, BF16 ~60 GB, sharded over both
    # A100s); edif-02/03 keep serving Qwen3.8. No vLLM release carries the
    # model yet: serve vLLM's branch image until one does (min 0.36.0).
    # https://recipes.vllm.ai/meta-models/Muse-Glimmer-1.5-30B
    # The image is built from zixi-qi/vllm@07131eeac9.
    image = "docker.io/vllm/vllm-openai:muse-glimmer-15@sha256:7c2f42c2f79cecbca77046bd57f0c61c43295b1d7d48cf63148d7b190f49940f";
    model = {
      name = "meta-models/Muse-Glimmer-1.5-30B";
      revision = "4bc2b4050e6e7ea0d989131dbe55d7eb5b1a72aa";
    };
    toolCallParser = "muse_glimmer";
    reasoningParser = "muse_glimmer";
    # The MTP default belongs to Qwen. Glimmer's DFlash drafter (+5.5 GB)
    # would eat most of the KV cache left next to the weights.
    speculativeConfig = null;
    # Native context is 1M; the KV cache holds ~870K tokens, so 256K leaves
    # room for three full-length requests at once (main agent + subagents).
    # Keep in step with glimmerContext in the private hm/cli-proxy-api.nix.
    maxModelLen = 262144;
    # Two A100s have room for the vision encoder next to the KV cache. The
    # encoder is profiled with one image and its cache is ~0.05 GiB, so the
    # limit costs next to nothing; chat sessions with screenshots hit 4 fast.
    maxImagesPerPrompt = 16;
    extraArgs = [
      "--generation-config"
      "auto"
      "--gpu-memory-utilization"
      "0.95"
    ];
  };

  # Pinned per host: bumping it changes stateful service defaults.
  # https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion
  system.stateVersion = "26.11";
}
