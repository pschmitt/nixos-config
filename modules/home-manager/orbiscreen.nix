{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.orbiscreen;
  toml = pkgs.formats.toml { };
in
{
  options.programs.orbiscreen = {
    enable = lib.mkEnableOption "Orbiscreen virtual display streaming";
    package = lib.mkPackageOption pkgs "orbiscreen" { };
    settings = lib.mkOption {
      inherit (toml) type;
      default = { };
      example = lib.literalExpression ''
        {
          encode.preferred_encoder = "x264";
        }
      '';
      description = ''
        Settings written to Orbiscreen's TOML configuration. The file is
        managed by Home Manager; change these settings here instead of using
        Orbiscreen commands that write to the configuration file.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];
    xdg.configFile."orbiscreen/orbiscreen.toml".source = toml.generate "orbiscreen.toml" cfg.settings;
  };
}
