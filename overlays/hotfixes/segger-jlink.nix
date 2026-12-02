{ prev }:
let
  inherit (prev) lib;
  # fetchurl with a curl that drops fetchurl's resume flags.
  fetchurl = prev.fetchurl.override (old: {
    curl = prev.writeShellScriptBin "curl" ''
      args=()
      while (($#))
      do
        case "$1" in
          -C|--continue-at)
            shift 2
            continue
            ;;
        esac
        args+=("$1")
        shift
      done
      exec ${lib.getExe' old.curl "curl"} "''${args[@]}"
    '';
  });
in
{
  # segger-jlink's source is a POST download (`curlOpts = "--data ..."`), and
  # curl 8.23 refuses to combine a request body with fetchurl's
  # `--continue-at -`: "curl: (43) HTTP upload cannot be resumed". The
  # fetch fails on every builder (seen on x86_64-linux for JLink V970, which
  # the nrf tools on the laptops pull in, also through nrfutil's headless
  # build). Fetch it with a curl that drops the resume flags; the output is a
  # fixed-output path, so nothing else changes.
  # Upstream: https://github.com/NixOS/nixpkgs/issues/580434
  # Remove when fetchurl no longer resumes POST downloads (that issue closed
  # and its fix in our nixpkgs pin).
  # Last reviewed 2026-12-02 against nixpkgs e713fda5e (curl 8.23.0); without
  # it the fetch fails, with it the download succeeds.
  segger-jlink = prev.segger-jlink.override { inherit fetchurl; };
  # nrfutil uses the headless build, a separate callPackage of the same file.
  segger-jlink-headless = prev.segger-jlink-headless.override { inherit fetchurl; };
}
