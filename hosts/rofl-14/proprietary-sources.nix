# nixbot's proprietary packages: their `requireFile` sources can't be built,
# so they are seeded into this store (nixbot's), from which the build nodes
# get them as inputs. They come from the password-protected blobs host
# (dedicated `nixbot` user).
{ config, pkgs, ... }:
{
  imports = [ ../../services/nix-proprietary-sources.nix ];

  sops = {
    secrets = {
      "blobs/nixbot-password" = config.sops.mkHostSecret { };
      "niks3-trusted/api-token" = config.sops.mkHostSecret { };
    };
    templates.blobs-netrc.content = ''
      machine blobs.${config.domains.main}
      login nixbot
      password ${config.sops.placeholder."blobs/nixbot-password"}
    '';
  };

  services.nix-proprietary-sources = {
    enable = true;
    packages = with pkgs; [
      ComicCode
      ComicCodeNF
      MonoLisa
      MonoLisa-Custom
      MonoLisa-CustomNF
      MonoLisaNF
      falcon-sensor-wiit
    ];
    netrcFile = config.sops.templates.blobs-netrc.path;
    niks3 = {
      serverUrl = "https://niks3-trusted.${config.domains.main}";
      tokenFile = config.sops.secrets."niks3-trusted/api-token".path;
      # The patched and unpatched variants share these archives.
      pins = {
        proprietary-source-comic-code = pkgs.ComicCode;
        proprietary-source-monolisa = pkgs.MonoLisa;
        proprietary-source-monolisa-custom = pkgs.MonoLisa-Custom;
      };
    };
  };
}
