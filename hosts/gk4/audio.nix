_: {
  # WirePlumber starts sources at 100%, which on this codec maxes both
  # "Capture" (+30 dB) and "Internal Mic Boost" (+30 dB): normal speech
  # clips hard. 40% (0.4^3 linear) keeps Capture and leaves the boost off.
  # Only the default for routes without saved state; the slider still sticks.
  services.pipewire.wireplumber.extraConfig."90-gk4-audio"."monitor.alsa.rules" = [
    {
      matches = [ { "device.name" = "alsa_card.pci-0000_c5_00.6"; } ];
      actions.update-props."device.routes.default-source-volume" = 0.064;
    }
  ];
}
