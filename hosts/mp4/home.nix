{
  # The Mi Pad 4's eMMC makes the thorough acceptance check (an offline
  # nixpkgs evaluation among others) take minutes per switch.
  nixpp.lifecycle.thorough = false;
}
