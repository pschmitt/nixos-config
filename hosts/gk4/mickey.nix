{ config, ... }:
{
  home-manager.users.${config.mainUser.username} = {
    imports = [ ../../modules/home-manager/mickey.nix ];

    programs.mickey = {
      enable = true;
      handoffAnimation = true;
      awayCursorIndicator = true;
      settings = {
        interface.handoff_animation_style = "edge-pulse";
        # lan-mouse's release chord: all four left modifiers bring the keyboard home.
        hotkeys.home = "LeftCtrl+LeftShift+LeftSuper+LeftAlt";
      };
      peers.ge2 = {
        address = "ge2.${config.domains.vpn}:4242";
        position = [
          (-5360)
          (-240)
        ];
      };
    };

    # The window border can meet Mickey's crossing edge.
    wayland.windowManager.hyprland.settings.config.general.hover_icon_on_border = false;
  };
}
