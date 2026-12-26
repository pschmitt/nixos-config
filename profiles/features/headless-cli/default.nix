# Interactive command-line extras for headless hosts with a personal shell
# (fnuc, lrz, rofl-wiit-01).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  timg = pkgs.writeShellApplication {
    name = "timg";
    text = builtins.replaceStrings [ "@TIMG_BIN@" ] [ (lib.getExe pkgs.timg) ] (
      builtins.readFile ./scripts/timg.sh
    );
  };
in
{
  imports = [ ../../../services/circus/cli.nix ];

  home-manager.users.${config.mainUser.username} = {
    imports = [ ../../../home-manager/services/notify-send-osc.nix ];

    home.packages = [
      # kitten icat for fzf-preview images (the outer terminal is a remote kitty)
      pkgs.kitty
      # Commands the yadm local plugins (qr, imagemagick, ocr) build on.
      pkgs.imagemagick
      pkgs.qrencode
      timg
      # speed test
      pkgs.blip
      (pkgs.tesseract.override {
        enableLanguages = [
          "deu"
          "eng"
          "fra"
        ];
      })
    ];
  };
}
