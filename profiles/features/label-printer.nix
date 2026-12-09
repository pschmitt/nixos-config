{
  inputs,
  pkgs,
  ...
}:

{
  # Brother P-touch Cube (PT-P300BT) label printer over Bluetooth RFCOMM.
  # printlabel drives pairing and discovery through bluetoothctl.
  hardware.bluetooth.enable = true;

  environment.systemPackages = [
    inputs.printlabel.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
