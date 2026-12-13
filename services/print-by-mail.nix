# Print by mail: the PDF and image attachments of mail to the print address
# go to the home printer, for senders on an allowlist whose mail passed DMARC.
# The address is an alias of this host's own mail account (services/mail).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.printByMail;
  account = "${config.networking.hostName}@${config.domains.main}";

  print-by-mail = pkgs.writers.writePython3Bin "print-by-mail" {
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./scripts/print-by-mail.py);
in
{
  imports = [ ./mail ];

  options.services.printByMail = {
    enable = lib.mkEnableOption "printing the attachments of mail sent to the print address";

    address = lib.mkOption {
      type = lib.types.str;
      default = "print@${config.domains.main}";
      description = "The print address: an alias of this host's mail account.";
    };

    aliases = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "printer@${config.domains.main}" ];
      description = "Further addresses that print the same way (also aliases of this host's mail account).";
    };

    printer = lib.mkOption {
      type = lib.types.str;
      default = "bro";
      description = "CUPS queue to print on.";
    };

    authservId = lib.mkOption {
      type = lib.types.str;
      default = "mail.${config.domains.main}";
      description = "Our mail server's name in Authentication-Results headers: only its DMARC verdict counts.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Senders allowed to print, one address per line.
    sops.secrets."print-by-mail/allowed-senders" = config.sops.mkHostSecret {
      owner = config.mainUser.username;
    };

    systemd.services.print-by-mail = {
      description = "Print the attachments of mail to ${cfg.address}";
      after = [
        "network-online.target"
        "cups.service"
      ];
      wants = [ "network-online.target" ];
      path = [
        config.services.printing.package
        pkgs.msmtp
      ];
      serviceConfig = {
        Type = "oneshot";
        # The mail account's password belongs to the main user.
        User = config.mainUser.username;
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe print-by-mail)
            "--host"
            "mail.${config.domains.main}"
            "--user"
            account
            "--password-file"
            config.sops.secrets."mail/brkn-lol".path
            "--address"
            cfg.address
          ]
          ++ lib.concatMap (a: [
            "--alias"
            a
          ]) cfg.aliases
          ++ [
            "--allowed-file"
            config.sops.secrets."print-by-mail/allowed-senders".path
            "--authserv-id"
            cfg.authservId
            "--local-domain"
            config.domains.main
            "--printer"
            cfg.printer
          ]
        );
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    systemd.timers.print-by-mail = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "1min";
      };
    };
  };
}
