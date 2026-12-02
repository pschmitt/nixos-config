{
  services = {
    # kmscon's GL text renderer fails on lrz's AMD Raven GPU (glyph texture
    # upload: INVALID_OPERATION), leaving the console black. Use software.
    kmscon.config.hwaccel = false;

    watchyourlan.interfaces = [
      "hass-br0"
      "wlp2s0"
    ];
  };
}
