{
  config,
  lib,
  pkgs,
  ...
}:
{
  users.users.github-actions = {
    isSystemUser = true;
    description = "Github Actions";
    group = "github-actions";
    shell = pkgs.bash;
    home = "/var/lib/github-actions";
    createHome = true;
    extraGroups = [
      "docker"
      "wheel"
    ];
    openssh.authorizedKeys.keys = config.mainUser.authorizedKeys ++ [
      # Github Actions (secret SSH_PRIVATE_KEY)
      # https://github.com/pschmitt/nixos-config/settings/secrets/actions
      # Plain ed25519: the runner's OpenSSH (9.6) has no ML-DSA.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINZr4BB/JM9xxVJyjXt3PgoVuEllP/HWmSFETi0Az4hv github-actions@nixos-config-2026-12"
    ];
  };

  users.groups.github-actions = { };
  nix.settings.trusted-users = lib.mkAfter [ "github-actions" ];
}
