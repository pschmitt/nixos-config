{ pkgs, ... }:
let
  # LSPrivilege only publishes a moving "pre-release": its assets are replaced
  # in place, so these hashes go stale. Refresh them from the release's asset
  # digests (`gh release view pre-release -R LSPosed/LSPrivilege --json assets`)
  # and push the zf10 system to the cache so older builds keep substituting.
  release = "5.15.206-android13-8-00056-g3f87b8704e9e-ab15683575";
  binary = pkgs.fetchurl {
    url = "https://github.com/LSPosed/LSPrivilege/releases/download/pre-release/lsprivilege";
    hash = "sha256-F9clg6xYwA/TVXkwIjRW7lE5SHkSwVV4ycLQs4Efi/k=";
  };
  profiles = pkgs.fetchurl {
    url = "https://github.com/LSPosed/LSPrivilege/releases/download/pre-release/LSPrivilege-kernel-profiles.zip";
    hash = "sha256-kw+DHQH2oJqIf1h68UmmQrg6sAK84ti27SfpfTw2+5c=";
  };
  profile = pkgs.runCommand "lsprivilege-zf10-profile" { nativeBuildInputs = [ pkgs.unzip ]; } ''
    unzip -p ${profiles} '${release}.bin' > "$out"
  '';
in
{
  nixpp = {
    bootScripts."lsprivilege.sh" = {
      source = ./scripts/lsprivilege-boot.sh;
      environment = "android";
    };
    # adbhub falls back to Wi-Fi ADB when the USB link is down.
    adbTcpPort = 5555;
    # Root comes from lsprivilege a while after boot (it sleeps 30 s first):
    # the boot scripts that need it (ADB port, Shizuku) wait for it.
    boot.rootWait = 600;

    nativeFiles = {
      ".local/share/lsprivilege/lsprivilege".source = binary;
      ".local/share/lsprivilege/${release}.bin".source = profile;
    };
  };

  # fzf can crash in the guest's Go scheduler with multiple processors.
  programs.fzf.package = pkgs.symlinkJoin {
    name = "fzf-zf10";
    paths = [
      pkgs.fzf
      pkgs.fzf.man
    ];
    meta = pkgs.fzf.meta // {
      outputsToInstall = [ "out" ];
    };
    passthru = { inherit (pkgs.fzf) version; };
    nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/fzf" --set GOMAXPROCS 1
    '';
  };

  # A double tap on the terminal opens the session sidebar.
  nixpp.settings.gestures.tap.double.action = "open-sidebar";
}
