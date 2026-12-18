{
  config,
  lib,
  options,
  ...
}:
let
  cfg = config.services.openssh.postQuantumHostKey;
  secretName = "ssh/host_keys/mldsa44-ed25519/privkey";

  # nixpkgs lists an mldsa44-ed25519 key in the default services.openssh.hostKeys
  # and has sshd-keygen create it when the file is missing.
  hostKey = lib.findFirst (k: k.type == "mldsa44-ed25519") null config.services.openssh.hostKeys;
in
{
  options.services.openssh.postQuantumHostKey.enable = lib.mkOption {
    type = lib.types.bool;
    default = builtins.pathExists config.sops.hostSopsFile;
    defaultText = lib.literalMD "whether the host has a host SOPS file";
    description = ''
      Use the hybrid post-quantum SSH host key (`ssh-mldsa44-ed25519`,
      OpenSSH >= 10.6) from the host SOPS file instead of the random one that
      sshd-keygen would generate on the host.

      The private half is the `ssh/host_keys/mldsa44-ed25519/privkey` secret of
      `sops.hostSopsFile`, installed where `services.openssh.hostKeys` expects
      the key, so that the public half pinned in the clients' known_hosts is
      the one sshd presents. Disable it on a host that has a host SOPS file but
      no such secret.
    '';
  };

  # Configurations without sops-nix (the ISOs, the rworkers) have no
  # sops.secrets to define.
  config = lib.optionalAttrs (options.sops ? secrets) (
    lib.mkIf (config.services.openssh.enable && cfg.enable) {
      assertions = [
        {
          assertion = hostKey != null;
          message = "services.openssh.postQuantumHostKey needs an mldsa44-ed25519 entry in services.openssh.hostKeys.";
        }
      ];

      sops.secrets.${secretName} = config.sops.mkHostSecret (
        {
          mode = "0400";
          # sshd keeps the key it loaded until it is restarted.
          restartUnits = [ "sshd.service" ];
        }
        // lib.optionalAttrs (hostKey != null) { inherit (hostKey) path; }
      );
    }
  );
}
