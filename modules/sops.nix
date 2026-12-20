{
  config,
  inputs,
  lib,
  options,
  pkgs,
  ...
}:

let
  cfg = config.sops.pqHostKey;
  secretName = "age/host_key/privkey";
  escapedKeyFile = lib.escapeShellArg cfg.keyFile;
in
{
  options.sops = {
    hostSopsFile = lib.mkOption {
      type = lib.types.path;
      default =
        inputs.nixos-config-private.outPath + "/hosts/${config.networking.hostName}/secrets.sops.yaml";
      description = "Host-specific SOPS file (overrides the shared default).";
    };

    mkHostSecret = lib.mkOption {
      type = lib.types.raw;
      internal = true;
      readOnly = true;
      description = ''
        Helper for declaring a secret stored in the host-specific sops file
        (`sops.hostSopsFile`), rather than the shared default set in
        `profiles/base/sops.nix`.

        Usage:
          sops.secrets."foo/bar" = config.sops.mkHostSecret { };
          sops.secrets."foo/baz" = config.sops.mkHostSecret { owner = "svc"; };
      '';
    };

    pqHostKey = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = builtins.pathExists (
          inputs.nixos-config-private.outPath
          + "/secrets/age-recipients/hosts/${config.networking.hostName}.pub"
        );
        defaultText = lib.literalExpression ''
          pathExists "''${nixos-config-private}/secrets/age-recipients/hosts/''${hostName}.pub"
        '';
        description = ''
          Decrypt with the host's post-quantum age identity (age1pq1...) in
          addition to the SSH host key. Its private half lives in the host
          sops file under `age.host_key.privkey`; every activation copies it
          to `keyFile`, so the next activation (and boot) can use it.
        '';
      };

      keyFile = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/sops-nix/key.txt";
        description = "Where the host's PQ age identity is kept.";
      };
    };
  };

  config = lib.mkMerge [
    { sops.mkHostSecret = attrs: { sopsFile = config.sops.hostSopsFile; } // attrs; }

    # Configurations without sops-nix (the ISOs, the rworkers, nested
    # evaluations) have no sops.age to set.
    (lib.optionalAttrs (options.sops ? age) (
      lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = !config.sops.useSystemdActivation;
            message = "sops.pqHostKey only supports sops-nix activation scripts";
          }
        ];

        sops = {
          age.keyFile = cfg.keyFile;
          secrets.${secretName} = config.sops.mkHostSecret { };
        };

        system.activationScripts = {
          # sops-install-secrets fails if age.keyFile is missing. Until the
          # first activation has decrypted the PQ key (through the SSH host
          # key), give it an empty one.
          sops-pq-key-init = lib.stringAfter [ ] ''
            if [[ ! -e ${escapedKeyFile} ]]; then
              mkdir -p -m 0700 "$(dirname ${escapedKeyFile})"
              (umask 077; : > ${escapedKeyFile})
            fi
          '';

          setupSecrets.deps = [ "sops-pq-key-init" ];

          sops-pq-key-sync = lib.stringAfter [ "setupSecrets" ] ''
            src=${lib.escapeShellArg config.sops.secrets.${secretName}.path}
            if [[ -s "$src" ]] && ! ${pkgs.diffutils}/bin/cmp -s "$src" ${escapedKeyFile}; then
              echo "installing post-quantum sops age key..."
              install -m 0600 "$src" ${escapedKeyFile}.tmp
              mv -f ${escapedKeyFile}.tmp ${escapedKeyFile}
            fi
          '';
        }
        // lib.optionalAttrs (lib.any (s: s.neededForUsers) (lib.attrValues config.sops.secrets)) {
          setupSecretsForUsers.deps = [ "sops-pq-key-init" ];
        };
      }
    ))
  ];
}
