# Inference settings for a guest with one A100 40GB (Ampere, PCIe).
#
# The bf16 Qwen3.8-27B (~55 GB) does not fit. The official FP8 build is ~29 GiB
# of weights; Ampere has no FP8 tensor cores, so vLLM runs it weight-only
# through Marlin kernels, activations stay in bf16. What is left of the 40 GiB
# holds the KV cache: only 16 of 64 layers use full attention, 64 KiB per
# token in bf16, so 64K tokens take 4 GiB. The 128K window of the dual-GPU
# host does not leave room for activations and CUDA graphs.
#
# Not yet validated on hardware: if vLLM aborts with a memory error at start,
# lower maxModelLen or --gpu-memory-utilization before anything else.
{ lib, ... }:
{
  services.edgeInference = {
    model = {
      name = lib.mkDefault "Qwen/Qwen3.8-27B-FP8";
      revision = lib.mkDefault "c3a462cc3d38cf351f3b26cbd763469eeb74ef81";
    };
    tensorParallelSize = lib.mkDefault 1;
    maxModelLen = lib.mkDefault 65536;
    extraArgs = [
      "--gpu-memory-utilization"
      "0.93"
    ];
  };
}
