# Inference settings for a guest with one A100 40GB (Ampere, PCIe).
#
# The bf16 Qwen3.8-27B (~55 GB) does not fit. The official FP8 build is ~29 GiB
# of weights; Ampere has no FP8 tensor cores, so vLLM runs it weight-only
# through Marlin kernels, activations stay in bf16. What is left of the 40 GiB
# holds the KV cache. On hardware (2026-12-12) 0.93 of the GPU leaves 4.12 GiB
# for it, while one 64K request needs 5.07 GiB (MTP drafts included, about
# 81 KiB per token): vLLM refused to start. 48K needs about 4 GiB; with the
# CUDA graphs for 64 sequences only 3.35 GiB was left at 0.93, so vLLM gets
# 0.96 of the GPU (nothing else runs on it). 48K was still too small: Claude
# Code's system prompt and tool definitions alone exceed it. An FP8 KV cache
# halves the bytes per token, which buys 96K. The 128K window of the dual-GPU
# host does not fit; CLIProxyAPI therefore serves these guests under their
# own model name with this window.
{ lib, ... }:
{
  services.edgeInference = {
    model = {
      name = lib.mkDefault "Qwen/Qwen3.8-27B-FP8";
      revision = lib.mkDefault "c3a462cc3d38cf351f3b26cbd763469eeb74ef81";
    };
    tensorParallelSize = lib.mkDefault 1;
    maxModelLen = lib.mkDefault 131072;
    # Trial: MTP drafts cost KV cache and weights this GPU cannot spare.
    speculativeConfig = lib.mkDefault null;
    extraArgs = [
      "--gpu-memory-utilization"
      "0.96"
      "--kv-cache-dtype"
      "fp8"
      # Every running sequence needs one Mamba (linear attention) state
      # block; at 48K (bf16 KV cache) only 77 fit, below vLLM's default of 256, and CUDA
      # graph capture refused to start.
      "--max-num-seqs"
      "16"
    ];
  };
}
