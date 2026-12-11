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
      default = false;
      description = ''
        Run the active acceptance check after HM activation with
        `--thorough` (an offline nixpkgs evaluation and repeated nvim/eza
        starts). On the phones it follows the guest system's
        `system.thoroughCheck`, which also covers the native controller's
        checks before and after the switch. The HM
        preflight check always runs the plain checks. Off by default: each
        thorough check takes minutes on slow storage and runs up to three
        times per switch. Run `nixpp-check-runtime --thorough` by hand instead.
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
