# Superwhisper: local/cloud dictation, https://superwhisper.com/linux.
# Replaces Handy (./handy.nix). On Hyprland Superwhisper binds its keys
# itself: hold Right Alt to talk, release to paste, Escape cancels.
# Settings, models and the license live in Superwhisper's own state; open
# them with `superwhisper settings --window`.
{ inputs, ... }:
{
  imports = [ inputs.superwhisper.homeManagerModules.default ];

  services.superwhisper.enable = true;
}
