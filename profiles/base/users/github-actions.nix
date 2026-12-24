# Upload account of the "Nix RPi Images" workflow. Its key can only store
# images below blobs/img, through scripts/ci-image-upload.sh: no shell, no
# forwarding, no sudo, no Docker, no Nix trust.
{
  lib,
  pkgs,
  ...
}:
let
  imageUpload = pkgs.writeShellApplication {
    name = "ci-image-upload";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    runtimeEnv = {
      IMAGE_ROOT = "/mnt/data/blobs/img";
      KEEP_IMAGES = 10;
      MAX_BYTES = 16 * 1024 * 1024 * 1024;
    };
    text = builtins.readFile ./scripts/ci-image-upload.sh;
  };
in
{
  users.users.github-actions = {
    isSystemUser = true;
    description = "Github Actions";
    group = "github-actions";
    # sshd runs the forced command through the login shell.
    shell = pkgs.bash;
    home = "/var/lib/github-actions";
    createHome = true;
    openssh.authorizedKeys.keys = [
      # Github Actions (secret SSH_PRIVATE_KEY)
      # https://github.com/pschmitt/nixos-config/settings/secrets/actions
      # Plain ed25519: the runner's OpenSSH (9.6) has no ML-DSA.
      ''restrict,command="${lib.getExe imageUpload}" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINZr4BB/JM9xxVJyjXt3PgoVuEllP/HWmSFETi0Az4hv github-actions@nixos-config-2026-12''
    ];
  };

  users.groups.github-actions = { };
}
