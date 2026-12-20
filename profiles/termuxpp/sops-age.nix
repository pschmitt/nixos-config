# The main user's post-quantum age identity on a TermuxPP phone, shipped like
# on NixOS hosts (sops.pqUserKey in modules/sops.nix): users/<user>/age/privkey
# of the host sops file.
#
# The guest has no host key of its own: the system layer and Home Manager both
# decrypt as the one Android UID, with ~/.config/sops/age/keys.txt. So that
# file stays a real file, the phone's identity, and Home Manager activation
# (which runs after the system layer's secrets) keeps it equal to the shipped
# key. On a fresh phone sops-nix generates a placeholder key there first; the
# SSH key decrypts until the shipped key has been copied over it.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  user = config.mainUser.username;
  keyFile = "${config.user.home}/.config/sops/age/keys.txt";
  secretName = "users/${user}/age/privkey";
  enable = builtins.pathExists (
    inputs.nixos-config-private.outPath
    + "/secrets/age-recipients/users/${user}@${config.networking.hostName}.pub"
  );
  secretPath =
    lib.replaceStrings [ "%r" ] [ config.nixpp.sops.runtimeDir ]
      config.sops.secrets.${secretName}.path;
in
lib.mkIf enable {
  sops = {
    age = {
      inherit keyFile;
      generateKey = true;
    };
    secrets.${secretName}.mode = "0400";
  };

  home-manager.users.${user} =
    { lib, ... }:
    {
      sops.age.keyFile = keyFile;

      home.activation.sopsPqUserKey = lib.hm.dag.entryBefore [ "sops-nix" ] ''
        src=${lib.escapeShellArg secretPath}
        dst=${lib.escapeShellArg keyFile}
        if [[ -s "$src" ]] && ! ${pkgs.diffutils}/bin/cmp -s "$src" "$dst"; then
          verboseEcho "Installing the post-quantum sops age key"
          run ${pkgs.coreutils}/bin/install -D -m 0600 "$src" "$dst.tmp"
          run ${pkgs.coreutils}/bin/mv -f "$dst.tmp" "$dst"
        fi
      '';
    };
}
