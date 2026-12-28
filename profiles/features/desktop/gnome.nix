{ pkgs, ... }:
{
  services.desktopManager.gnome.enable = true;
  # Keep X11 session support and tools (xrandr, xprop, xauth) available;
  # Home Manager GUI gating uses dotfiles.desktop.enable instead.
  services.xserver.enable = true;

  environment.gnome.excludePackages = with pkgs; [
    # evince # document viewer
    # gnome-characters
    atomix # puzzle game
    cheese # webcam tool
    epiphany # web browser
    geary # email reader
    gedit # text editor
    gnome-music
    gnome-terminal
    gnome-tour
    hitori # sudoku game
    iagno # go game
    tali # poker game
    totem # video player
  ];
}
