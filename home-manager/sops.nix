{
  config,
  hostname,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Post-quantum age identity (age1pq1...) of this user on this host, if it
  # has one: the public half is a recipient in the private .sops.yaml. On
  # NixOS the system decrypts it (host.sopsAgeKeyFile) and it is linked to
  # the path the sops CLI reads; elsewhere (TermuxPP) it is a local file.
  pqKeyFile = "${config.xdg.configHome}/sops/age/keys.txt";
  systemPqKeyFile = config.host.sopsAgeKeyFile;
  hasPqKey = builtins.pathExists (
    inputs.nixos-config-private.outPath
    + "/secrets/age-recipients/users/${config.mainUser.username}@${hostname}.pub"
  );

  # DIRTYFIX for ssh keys transferred via nixos-anywhere's --extra-files option
  # All files are owned by root, which makes sops-nix unhappy
  fixSshOwnership = pkgs.writeShellScript "hm-fix-ssh-ownership" ''
    SUDO_BIN="/run/wrappers/bin/sudo"
    DIR='${config.mainUser.homeDirectory}/.ssh'

    if [[ ! -d "$DIR" ]]
    then
      exit 0
    fi

    echo "Ensuring ownership on $DIR"
    if ! "$SUDO_BIN" -n ${pkgs.coreutils}/bin/chown \
       -R "${config.mainUser.username}:${config.mainUser.username}" "$DIR"
    then
      echo "Could not change ownership on $DIR (needs passwordless sudo)" >&2
      exit 1
    fi
  '';

in
{
  imports = [ inputs.sops-nix.homeManagerModules.sops ];

  sops = {
    defaultSopsFile = config.host.sopsDefaultFile;
    age = {
      generateKey = false;
      keyFile = if systemPqKeyFile != null then systemPqKeyFile else lib.mkIf hasPqKey pqKeyFile;
      sshKeyPaths = [ "${config.mainUser.homeDirectory}/.ssh/id_ed25519" ];
    };
  };

  home.file.".config/sops/age/keys.txt" = lib.mkIf (systemPqKeyFile != null) {
    source = config.lib.file.mkOutOfStoreSymlink systemPqKeyFile;
  };

  # Only relevant on hosts provisioned via nixos-anywhere (root-owned keys).
  systemd.user.services.sops-nix.Service.ExecStartPre = lib.mkIf config.host.provisionSshKeys (
    lib.mkBefore [ "-${fixSshOwnership}" ]
  );
}
