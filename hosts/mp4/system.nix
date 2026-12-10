{ pkgs, ... }:
let
  # Approves a pending Trade Republic web login in the TR app; Home Assistant's
  # traderepublic integration runs it with the PINs on stdin.
  tr-approve = pkgs.writeShellApplication {
    name = "tr-approve";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
    ];
    # su comes from the user's profile, on sshd's PATH.
    text = builtins.readFile ./scripts/tr-approve.sh;
  };

  # Home Assistant's SSH key (hass-fnuc in modules/main-user.nix).
  hassKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKtJvOe/V+obZ1lS2L/qUAUVDUSFapVKin07BUZSHAU7";
in
{
  # Home Assistant may run nothing on the tablet but the approval.
  services.sshd.extraAuthorizedKeys = [
    ''command="${tr-approve}/bin/tr-approve",restrict ${hassKey}''
  ];
}
