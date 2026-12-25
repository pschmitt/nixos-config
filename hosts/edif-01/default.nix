# EDGE inference guest (dual A100). Not a rofl-style cloud VM: the site's
# network has no inbound path. wiit-edge-002 has a direct uplink now (no
# egress proxy), so the guest joins NetBird; the Rancher route (openstack-vm-
# proxy) stays as a fallback. It is installed on the existing OpenStack guest
# (see tofu/edge-inference in the private repo).
{ lib, ... }:
{
  imports = [
    ../../profiles/features/network/netbird.nix
    ../../profiles/specializations/edge-inference-guest
  ];

  # The image module leaves the name to the metadata service; pin it.
  networking.hostName = lib.mkForce "edif-01";

  # Non-ephemeral NetBird peer in the wiit-edge group (plus servers, cloud).
  services.netbird.setupKeyName = "wiit-edge";

  # edif-01 and edif-02 share wiit-edge-002's uplink (a vLLM image is
  # ~26 GB): fixed slots three hours apart, no random delay. edif-02 05:00,
  # edif-03 (own site, egress proxy) 03:30.
  system.autoUpgrade.dates = "02:00";

  services.edgeInference = {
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
    maxVideosPerPrompt = 1;
    # The model's own file allows 600 frames, and vLLM reserves encoder memory
    # for all of them: too little KV cache is left for the 256K window. vLLM
    # ignores num_frames in --mm-processor-kwargs. Upstream's file with
    # num_frames = 32 (videoFrames); refresh it with the model revision.
    processorConfig = ../../services/edge-inference/muse-glimmer-processor-config.json;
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
