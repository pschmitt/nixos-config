{ inputs, pkgs, ... }:
{
  nix.settings = {
    extra-substituters = [
      "https://ghostty.cachix.org"
    ];
    trusted-public-keys = [
      "ghostty.cachix.org-1:QB389yTa6gTyneehvqG58y0WnHjQOqgnA+wBnpWWxns="
    ];
  };

  environment.systemPackages = with pkgs; [
    # terminals
    alacritty
    foot
    pkgs.master.kitty
    inputs.ghostty.packages.${pkgs.stdenv.hostPlatform.system}.default
    wezterm

    # files and docs
    evince
    file-roller
    gnome-font-viewer
    imv # image viewer
    loupe
    inputs.luciole.packages.${pkgs.stdenv.hostPlatform.system}.default

    # wayland
    wayvnc
    wdisplays
    wlr-randr

    # input emulation
    dotool
    libinput # libinput debug-events
    wlrctl
    wtype
    ydotool

    # secrets
    libsecret # secret-tool
    pinentry-gnome3 # with curses and tty fallbacks

    # misc apps
    gparted
    remmina
    usbimager # etcher alternative
    virt-manager

    # images
    chafa
    qrencode
    tesseract
    timg
    zbar # provides zbarimg, for reading qr codes
  ];
}

# vim: set ft=nix et ts=2 sw=2 :
