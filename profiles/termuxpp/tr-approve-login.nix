# Lets Home Assistant approve Trade Republic web logins on this phone:
# tr-approve-login drives the Trade Republic app as root (input, uiautomator)
# and Home Assistant's traderepublic integration runs it over SSH with the
# PINs on stdin. Its key may run nothing else.
{ pkgs, ... }:
let
  tr-approve-login = pkgs.writeShellApplication {
    name = "tr-approve-login";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
    ];
    # su comes from the user's profile, on sshd's PATH.
    text = builtins.readFile ./tr-approve-login.sh;
  };

  # Home Assistant's SSH keys (hass-fnuc in modules/main-user.nix).
  hassKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKtJvOe/V+obZ1lS2L/qUAUVDUSFapVKin07BUZSHAU7"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEzJnF25HIzLBn4HfBrfHbeOlQ5Ik02JuDiZe2Y98suB"
  ];
in
{
  nixpp.sshd.extraAuthorizedKeys = map (
    key: ''command="${tr-approve-login}/bin/tr-approve-login",restrict ${key}''
  ) hassKeys;
}
