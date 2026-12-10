{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.nixpp.nativeFiles;
  install = "${pkgs.coreutils}/bin/install";
  mv = "${pkgs.coreutils}/bin/mv";
in
{
  # Files for TermuxPP's native (Android) side: Tasker launchers, boot
  # scripts. Native code cannot follow links into the guest store, so these
  # are copied into the app's native home on every activation.
  options.nixpp.nativeFiles = mkOption {
    type = types.attrsOf (
      types.submodule {
        options = {
          source = mkOption {
            type = types.path;
            description = "File to copy.";
          };
          mode = mkOption {
            type = types.str;
            default = "700";
            description = "Permissions of the copy.";
          };
        };
      }
    );
    default = { };
    example = lib.literalExpression ''
      { ".config/termuxpp/boot/hello.sh".source = ./hello.sh; }
    '';
    description = "Files copied into the TermuxPP app's native home, keyed by path relative to it.";
  };

  config = lib.mkIf (cfg != { }) {
    home.activation.installNativeFiles = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      nativeHome=
      case "''${NIXPP_RUNTIME:-}" in
        /android/*/.local/share/termuxpp-nix)
          nativeHome="''${NIXPP_RUNTIME%/.local/share/termuxpp-nix}"
          ;;
        *)
          if [[ -d /data/data/dev.pschmitt.termux/files/home ]]
          then
            nativeHome=/data/data/dev.pschmitt.termux/files/home
          fi
          ;;
      esac
      if [[ -z $nativeHome ]]
      then
        warnEcho "nixpp.nativeFiles: TermuxPP's native home not found (NIXPP_RUNTIME=''${NIXPP_RUNTIME:-unset}); not installing ${toString (lib.attrNames cfg)}"
      else
        ${lib.concatStrings (
          lib.mapAttrsToList (path: f: ''
            run ${install} -Dm${f.mode} ${f.source} "$nativeHome/${path}.new"
            run ${mv} -fT -- "$nativeHome/${path}.new" "$nativeHome/${path}"
          '') cfg
        )}
      fi
      unset nativeHome
    '';
  };
}
