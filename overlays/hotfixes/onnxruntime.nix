{ prev }:
{
  # OpenVINO accepts an invalid Scatter index instead of returning an error, so
  # Scatter.InvalidIndex fails. Keep testing the other providers. Local fix;
  # remove when that test passes with OpenVINO. Hydra's cached builds pass, so
  # a substitute proves nothing: test with `nix build --rebuild`.
  # Last reviewed 2026-12-24: unpatched rebuilds on an rworker fail on nixpkgs
  # 23bf3288d87fd6d46b0f2ef6e7050b770839f5d6 (1.27.1) and on nixpkgs-master
  # 312c8f75ae877a556ab5106edf0dbfe87f694515 (1.32.0), so both sets need it.
  onnxruntime = prev.onnxruntime.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./onnxruntime-scatter-openvino.patch ];
  });
}
