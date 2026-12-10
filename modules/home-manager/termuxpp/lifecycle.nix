{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.nixpp.lifecycle;
  check-runtime = pkgs.writeShellApplication {
    name = "nixpp-check-runtime";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 -I ${./scripts/check-runtime.py} "$@"
    '';
  };
in
{
  options.nixpp.lifecycle = {
    enable = lib.mkEnableOption "Android acceptance checks during standard Home Manager activation";

    thorough = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run the acceptance checks with `--thorough` (an offline nixpkgs
        evaluation and repeated nvim/eza starts): the active check after HM
        activation and, through the system manifest's `thoroughCheck`, the
        native controller's checks before and after the switch. The HM
        preflight check always runs the plain checks. Disable on devices with
        slow storage, where each thorough check takes minutes.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home = {
      packages = [ check-runtime ];
      activation = {
        androidPreflight = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
          if [[ -f /etc/ssh/sshd_config ]]
          then
            run ${pkgs.openssh}/bin/sshd -t -f /etc/ssh/sshd_config
          fi
          run ${check-runtime}/bin/nixpp-check-runtime --isolated --generation "$newGenPath"
        '';

        androidAcceptance = lib.hm.dag.entryAfter [ "linkGeneration" "onFilesChange" "installPackages" ] ''
          run env NIX_CONF_DIR=${lib.escapeShellArg "${config.xdg.configHome}/nix"} \
            ${check-runtime}/bin/nixpp-check-runtime --generation "$newGenPath"${lib.optionalString cfg.thorough " --thorough"}
        '';
      };
    };
  };
}
