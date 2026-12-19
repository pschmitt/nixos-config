# The remote builder role: nixbot's host logs in as nix-remote-builder over
# NetBird and builds through this host's nix daemon.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  boot.kernelParams = [
    "console=tty0"
    # The autoscaler reads the host key from the serial console log.
    "console=ttyS0,115200"
  ];

  networking = {
    # Each worker is named by its creator; rworker-bootstrap (workerControl)
    # sets that OpenStack name as the (transient) hostname at boot.
    hostName = "";
    useNetworkd = true;
  };

  users = {
    mutableUsers = false;
    # No passwords anywhere; logins by SSH key only, and the main user's keys
    # work for every account. nix-remote-builder serves nixbot; rworker, the
    # login of every rworker worker (rworker's nixosModules.workerImage), also
    # takes the creator's key from the user-data (workerControl); both rworker
    # and the main user have passwordless sudo (a worker is disposable and only
    # its creator gets in, so root there is for debugging: gdb, /proc, dmesg).
    allowNoPasswordLogin = true;
    groups.nix-remote-builder = { };
    users = {
      ${config.mainUser.username} = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
        shell = pkgs.bash;
        openssh.authorizedKeys.keys = config.mainUser.authorizedKeys;
      };
      # The account itself (group, shell, job directory) comes from rworker's
      # worker module.
      rworker = {
        # Plus the creator's keys from the user-data (workerControl).
        openssh.authorizedKeys.keys = config.mainUser.authorizedKeys;
        extraGroups = [ "wheel" ];
        packages = [
          pkgs.git
          pkgs.jq
          pkgs.rsync
          pkgs.tmux
        ];
      };
      nix-remote-builder = {
        isSystemUser = true;
        group = "nix-remote-builder";
        shell = pkgs.bash;
        # Same keys as profiles/base/users/nix-remote-builder.nix.
        openssh.authorizedKeys.keys = config.mainUser.authorizedKeys ++ [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICyWHQNmz85w1IPJIzmK6DFg2T0XOOazVjeymiaCb98 nix-remote-builder@nixos-config"
          "ssh-mldsa44-ed25519 AAAAE3NzaC1tbGRzYTQ0LWVkMjU1MTkAAAVAqdKITO9mJXpbALfJMBhFJ9+74+EdAqS+oxW9Z1klBpf0S+vmJoagtaPMjZ3eDd7LhQNwNZpTrYD1m/FTjXWFKTaPicmvVssgNwuqjt27hTcwax2rIADjKGofVVoV7kc2c9Ozp2BUTuJyTIMBjTGD9F42ChQVWYJTFvV/JjMW5DeUmO7kTiUPnbHRN7Ke20tnr+KnIFbhpK55rEAUozFAqDFi5yJZfw+NNf753jSQSuLCsCPNzOO1gAHkLkZXxWDTy8/1PPCKdKjj7rIP+/NACGwEPhjnUaRz9CmSDweD7ZMhhedwWJUPDZ8upeFldmiZLVz7AMALsvJzUMEBTN2eg2Xo14d0Hg4LQTTJwfTQ/IZzJtoLz1OVMb/ABN/ZhIjka1REv3FZa9YYNmpm5d3WfMYJhPxeTbg8HVqfLvf8s+EuiXixGF8a2v06J3L8hROp35B16n7tBYz76vFiQcQ7NOMtELsgDSRVnGqJq8nLhDIFrI76Qo7A0A79be0z+okEvu+v2jrDJJRzCmSJG+W9rZlmneP/EzrEsalF47luO4SD6fhtbASZdxuE9yXYUY39Zfp+geemlLbl56Wb/rivmyn+6rNm0P4i5UHVyo9sPQsR08BcnjM1US5JsOuaZR2jrsd6nGwSwmRbwX/y7WN6KK0Tzckzu+Ldi42zHfQckfuKC7BNW0KhCwNs7Hd3g3bvEDG/IjPLxBzysiEHirNScacDXZgtTXgwRbz0Ff0VCVhy96SGCupiKbsCyL4DtP1IMut16/bAWnJQL09LfF7fCtXnVt4iziMAzwtmI7TTPl9YdBWkKZar3iuW2ZanNmc4K0is6A8qRQDtI/7tNmgiF70EFihLjCHGEpvk8w8RJYoQXCUFFs3DoTVuQG2v2PzHvZQYClDbg158MGpuwiYfO7GpxQJjMAdEVuZe968OLAerQ55Rr5qW3L0zPmFJj+EyIEfIZMANrY68i/Uh8GxQDx244CXIMVtRKz5Sc0BF7s8Hak3CboMIEIEBI8xfZuUXCCcrhrBNYcVQ4eFr8BV+sjunIttGLsFJ4VSP+8wqP/4mR+NBmLwxQfnaLaXCxe8Cb0R+64/cDgqZWlSnOX9jiBIzhN3ZSx5Sc/gphUOTTBBwAUeGh8uS9MqAbAK/zC5pqS6/CdLAwGVlUwBeeWOjAIoXPuQLQ6ZJPk0VhC/BnFo2B88/00sDfZXQUn/6IZsMsA35ZwbEOHrCJ1ZmvtlHncG5eqOR9K8VMI3J2HmORTKe6w2x+5H0PXYHJJkcKWMbD0biELAGdG2t43ethDQkDWl5BtVhyF8JpGQuqsgxMLBjJNSlonY8JCyZwhQSjLqRuhAHY05D3hfkVljW28mDpPGHqpX1tr8riHD2Qmk+P6CjpSty1puwFKpm12tb/zEkrIqdPzCkRne8zhG98udQu16008Ea9uUrVn87IC5CD2g2ERPlKfAIzqQNjY06gMS7YxVpDrMKUrD7Qoit4j5iAEIdiln563UZECMWVYwKUmUXvpRCVljNO/4TepId0YLlHI3oxMqGhonI4JHTXgaMaUUtS7c82juiCKwUJLfp5nKrQlgusJ210NCYsmeUJANpfQDIPZH33hR07EwaSOYMBFZPt5HBTvX0/cykJlqmR26J7cpRphFxj5MNxOvyq6lOM+BxOGflhYzSTto94qdKEvEBkHXNAGZezk0qPulCyBlIeCh9SfRdd04Lo4lVcp/ShVaRDvsHX6MI6OVm0vPsY0uCcA6313N9Vpbpm3jbSsRT9fBNZAyRuUKTlUmy+seu nix-remote-builder-pq@nixos-config"
        ];
      };
    };
  };

  services.openssh = {
    enable = true;
    # Reachable over the overlays only (workerControl).
    openFirewall = false;
    hostKeys = [
      {
        type = "ed25519";
        path = "/etc/ssh/ssh_host_ed25519_key";
      }
    ];
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      AllowUsers = [
        "nix-remote-builder"
        config.rworker.worker.user
        config.mainUser.username
      ];
    };
    # Plus the keys handed over in the user-data, written at boot to
    # /run/ssh-authorized-keys/%u (rworker's workerControl module).
  };

  # Cross-arch builds (e.g. the aarch64 oci-* hosts) through qemu-user. This
  # also registers aarch64-linux in nix's extra-platforms, so the worker
  # accepts such derivations. Emulation is slow; it is for closures that are
  # not in any cache, not for routine builds.
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    # The rworker account is trusted too (rworker's worker module): ad-hoc
    # workers belong to one user and are thrown away, so it may use the worker
    # as a remote builder (rworker builder).
    trusted-users = [ "nix-remote-builder" ];
    system-features = [
      "nixos-test"
      "benchmark"
      "big-parallel"
      "kvm"
    ];
    connect-timeout = 5;
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://cache.numtide.com"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      # nixbot's own store (harmonia on the nixbot host), signing what it
      # hands to the workers.
      "rofl-14:XkEHSleW71wOnEnAcTZnYi/badnlAJAUxt6SIzbYsG8="
    ];
  };

  # The runtime Nix configuration may contain access tokens. Loading it from
  # the global config makes Nix discard the whole config for service users that
  # cannot read it. Give it only to the daemon and authorized worker users.
  systemd = {
    services = {
      # The daemon does the substituting, so it needs the credentials.
      nix-daemon.environment = {
        AWS_SHARED_CREDENTIALS_FILE = "/run/rworker-nix/aws-credentials";
        NIX_USER_CONF_FILES = "/run/rworker-nix/nix.conf";
      };
      # nix-daemon reads its configuration only at start. The client doesn't
      # use sudo, so a path unit (root) restarts the daemon when it replaces
      # nix.conf. The client pushes the credentials first, nix.conf last.
      rworker-nix-config = {
        description = "Restart nix-daemon for the cache settings pushed by rworker";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/bin/systemctl restart nix-daemon.service";
        };
      };
    };
    paths.rworker-nix-config = {
      description = "Cache settings pushed by rworker";
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathChanged = "/run/rworker-nix/nix.conf";
    };
  };

  # rworker's workerControl module prints the SSH host key to the serial
  # console, where the autoscaler and rworker read and pin it.

  # Homes (ad-hoc work trees, caches) and temporary files live on the
  # encrypted partition too: the root is a 16 GiB tmpfs in RAM, which big
  # compiles (rustc and linker temp files in /tmp) filled up.
  fileSystems =
    lib.mapAttrs
      (_path: dir: {
        device = "/nix/.rw-store/${dir}";
        fsType = "none";
        options = [ "bind" ];
        depends = [ "/nix/.rw-store" ];
        # Mounted in the initrd, so activation creates the homes on it rather
        # than on the tmpfs root underneath.
        neededForBoot = true;
      })
      {
        "/home" = "home";
        "/tmp" = "tmp";
        "/var/tmp" = "var-tmp";
        # The jobs and their logs (rworker.worker.jobsDirectory).
        "/var/lib/rworker" = "var-lib-rworker";
      };
  rworker.worker.jobMembers = [ config.mainUser.username ];
  systemd.tmpfiles.rules = [
    "d /home/rworker/.config 0700 rworker rworker -"
    "d /home/rworker/.config/nix 0700 rworker rworker -"
    "L /home/rworker/.config/nix/nix.conf - - - - /run/rworker-nix/nix.conf"
    "d /root/.config 0700 root root -"
    "d /root/.config/nix 0700 root root -"
    "L /root/.config/nix/nix.conf - - - - /run/rworker-nix/nix.conf"
    "d /nix/.rw-store/home 0755 root root -"
    "d /nix/.rw-store/tmp 1777 root root -"
    "d /nix/.rw-store/var-tmp 1777 root root -"
    "d /nix/.rw-store/var-lib-rworker 0755 root root -"
    "d /run/rworker-nix 0700 rworker rworker -"
    # rworker's control host writes the worker's own niks3 push token here
    # (as nix-remote-builder); the rworker account reads it.
    "d /run/rworker-niks3 2750 nix-remote-builder rworker -"
  ];

  # The sudo of the main user and rworker; there are no passwords to ask for.
  security.sudo.wheelNeedsPassword = false;

  documentation.enable = false;
  environment = {
    defaultPackages = [ ];
    # Small tools every login wants (/run/rworker/metadata.json is JSON),
    # and rworker-metadata, which shows what this worker is.
    systemPackages = [
      pkgs.curl
      pkgs.jq
      (pkgs.writeShellApplication {
        name = "niks3";
        runtimeInputs = [ pkgs.niks3 ];
        text = builtins.readFile ./scripts/niks3.sh;
      })
      (pkgs.writeShellApplication {
        name = "rworker-metadata";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.gawk
          pkgs.iproute2
          pkgs.jq
        ];
        text = builtins.readFile ./scripts/rworker-metadata.sh;
      })
    ];
  };
}
