# Inference settings for a guest with one A100 40GB (Ampere, PCIe).
#
# The bf16 Qwen3.8-27B (~55 GB) does not fit. The official FP8 build is ~29 GiB
# of weights; Ampere has no FP8 tensor cores, so vLLM runs it weight-only
# through Marlin kernels, activations stay in bf16. What is left of the 40 GiB
# holds the KV cache, and Claude Code's opening request alone (system prompt
# and tool definitions) is about 49K tokens. Measured on hardware (2026-12-12):
# with a bf16 KV cache, MTP and 64 sequences not even 48K fit; with an FP8 KV
# cache still only 72K. Without MTP drafts (their weights and KV) and with CUDA
# graphs for 16 sequences instead of 64, the cache holds 175K tokens, enough
# for the dual-GPU host's 128K window, so all guests serve as one pool.
{ lib, ... }:
{
  services.edgeInference = {
    model = {
      name = lib.mkDefault "Qwen/Qwen3.8-27B-FP8";
      revision = lib.mkDefault "c3a462cc3d38cf351f3b26cbd763469eeb74ef81";
    };
    tensorParallelSize = lib.mkDefault 1;
    maxModelLen = lib.mkDefault 131072;
    speculativeConfig = lib.mkDefault null;
    maxImagesPerPrompt = lib.mkDefault 16;
    maxVideosPerPrompt = lib.mkDefault 1;
    # 4096 tokens at most per image (4 megapixels) or video (all frames
    # together). The model's own limit is 16384 per image; the encoder memory
    # vLLM reserves for that leaves no room for the 128K window. With these
    # limits the cache holds 148K tokens (175K without vision).
    mmProcessorKwargs = lib.mkDefault {
      images_kwargs.size = {
        longest_edge = 4194304;
        shortest_edge = 65536;
      };
      videos_kwargs.size = {
        longest_edge = 8388608;
        shortest_edge = 4096;
      };
    };
    extraArgs = [
      "--gpu-memory-utilization"
      "0.96"
      "--kv-cache-dtype"
      "fp8"
      # Every running sequence also needs one Mamba (linear attention) state
      # block, and CUDA graphs are captured per batch size; one user's
      # sessions and subagents stay well below 16.
      "--max-num-seqs"
      "16"
    ];
  };
}
