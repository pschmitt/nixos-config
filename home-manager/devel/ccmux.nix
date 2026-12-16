{
  config,
  lib,
  pkgs,
  ...
}:
# ccmux keeps UI state in state.json, so the config can be read-only.
# the dependency hash in pkgs/ccmux is x86_64 only
lib.mkIf pkgs.stdenv.hostPlatform.isx86_64 {
  home.packages = [ pkgs.ccmux ];

  xdg.configFile."ccmux/ccmux.json".source = (pkgs.formats.json { }).generate "ccmux.json" {
    additionalClaudeConfigDirs = map (dir: "${config.xdg.configHome}/${dir}") [
      "claude"
      "claude-auto"
      "claude-work"
    ];
    iconStyle = "nerdfont";
    # upstream's default layout, minus the agent version
    columns.row1.right = {
      default = [ "pane" ];
      xs = [
        "agent:short"
        "pane"
      ];
      sm = [
        "agent:short"
        "pane"
        "time"
      ];
      md = [
        "agent"
        "pane"
        "time"
      ];
    };
  };
}
