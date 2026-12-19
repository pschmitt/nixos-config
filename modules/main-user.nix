{ inputs, lib, ... }:

{
  options.mainUser = {
    username = lib.mkOption {
      type = lib.types.str;
      default = "pschmitt";
      description = "Main user's username.";
    };

    fullName = lib.mkOption {
      type = lib.types.str;
      default = "Philipp Schmitt";
      description = "Main user's full name.";
    };

    email = {
      personal = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Main user's personal email address.";
      };

      work = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Main user's work email address.";
      };
    };

    homeDirectory = lib.mkOption {
      type = lib.types.path;
      default = "/home/pschmitt";
      description = "Main user's home directory.";
    };

    sshKey = lib.mkOption {
      type = lib.types.path;
      default = "/home/pschmitt/.ssh/id_ed25519";
      description = "Main SSH key (used for age decryption)";
    };

    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      # Locked in flake.lock (github-keys input).
      default = lib.splitString "\n" (lib.strings.fileContents inputs.github-keys);
      defaultText = lib.literalMD "the keys published at <https://github.com/pschmitt.keys>";
      description = "Main SSH authorized keys file";
    };

    extraAuthorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Authorized keys not sourced from GitHub (e.g. internal service keys and
        key types GitHub does not accept, such as mldsa44-ed25519). Definitions
        from several modules are concatenated.
      '';
    };
  };

  # A definition, not the option default: a default is dropped as soon as any
  # other module (e.g. the private repo) sets the option.
  config.mainUser.extraAuthorizedKeys = [
    # hass-fnuc
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKtJvOe/V+obZ1lS2L/qUAUVDUSFapVKin07BUZSHAU7"
    # hass-fnuc, rotated key (HA's asyncssh and OpenSSH have no ML-DSA)
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEzJnF25HIzLBn4HfBrfHbeOlQ5Ik02JuDiZe2Y98suB root@hass-fnuc-2026-12"
  ];
}
