{
  config,
  lib,
  pkgs,
  ...
}:
let
  # A one-hour token, signed on the cache server: nothing long-lived lives here.
  token = pkgs.writeShellApplication {
    name = "niks3-token-ssh";
    runtimeInputs = [
      pkgs.inetutils
      pkgs.openssh
    ];
    text = ''
      exec ssh -o BatchMode=yes rofl-10 sudo niks3-trusted-mint-token "$(hostname)"
    '';
  };

  # `niks3 push` and `niks3 pins` (what `declaroid fetch --push` runs) with the
  # server and the token filled in.
  niks3 = pkgs.writeShellApplication {
    name = "niks3";
    text = ''
      if [[ ''${1:-} == push ]]
      then
        shift
        export NIKS3_SERVER_URL="''${NIKS3_SERVER_URL:-https://niks3-trusted.${config.domains.main}}"
        exec ${lib.getExe pkgs.niks3} push --auth-token-script ${lib.getExe token} "$@"
      fi
      if [[ ''${1:-} == pins && -n ''${2:-} ]]
      then
        # flags go before the positional arguments
        sub="$2"
        shift 2
        export NIKS3_SERVER_URL="''${NIKS3_SERVER_URL:-https://niks3-trusted.${config.domains.main}}"
        exec ${lib.getExe pkgs.niks3} pins "$sub" --auth-token-script ${lib.getExe token} "$@"
      fi
      exec ${lib.getExe pkgs.niks3} "$@"
    '';
  };
in
{
  home.packages = [ niks3 ];
}
