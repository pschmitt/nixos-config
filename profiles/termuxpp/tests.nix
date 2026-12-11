{ inputs, systems }:
let
  check =
    hostname: guest:
    let
      home = guest.config.home-manager.configuration;
      c = home.config;
      system = guest.config;
      # The host's prompt.nix reaches its Home Manager configuration.
      expectedColor = (import (../../hosts + "/${hostname}/prompt.nix")).dotfiles.promptColor;
      configFiles = builtins.attrNames c.xdg.configFile;
    in
    assert c.home.homeDirectory == "/home/pschmitt";
    assert c.home.username == "pschmitt";
    # Home Manager's user is the system's (termuxpp's integration).
    assert c.home.username == system.user.name && c.home.homeDirectory == system.user.home;
    # Both sops layers: the system's and Home Manager's (termuxpp's
    # nix/system/sops-tests.nix covers their behavior).
    assert c.home.activation ? sops-nix;
    assert c.sops.defaultSecretsMountPoint == "%r/secrets.d";
    assert system.sops.defaultSecretsMountPoint == "/run/secrets.d";
    assert system.sops.defaultSymlinkPath == "/run/secrets";
    assert system.system.build.secretsActivation != null;
    assert c.nixpp.lifecycle.thorough == system.system.thoroughCheck;
    assert builtins.all (p: builtins.elem p c.home.packages) [
      home.pkgs.openstackclient-full
      home.pkgs.kubectl
      home.pkgs.kubernetes-helm
      home.pkgs.opentofu
      home.pkgs.ansible
    ];
    assert builtins.elem home.pkgs.jc c.home.packages;
    assert c.nixpp.androidBridge.enable;
    assert c.nixpp.lifecycle.enable;
    assert builtins.elem "writeBoundary" c.home.activation.androidPreflight.before;
    assert builtins.elem "linkGeneration" c.home.activation.androidAcceptance.after;
    assert builtins.elem "onFilesChange" c.home.activation.androidAcceptance.after;
    assert builtins.elem "installPackages" c.home.activation.androidAcceptance.after;
    assert c.programs.home-manager.enable;
    assert builtins.match "file:///nix/store/.*" c.nix.settings.flake-registry != null;
    assert c.nixpp.rworker.enable;
    assert c.nixpp.rworker.controller != null;
    # px5 has no cache credentials yet: no upgrade cache.
    assert
      c.nixpp.upgradeCache == null
      || c.nixpp.rworker.awsCredentialsFile == c.nixpp.upgradeCache.credentials_file;
    assert c.nixpp.rworker.system == "aarch64-linux";
    assert builtins.elem c.programs.eza.package c.home.packages;
    assert c.programs.eza.package == home.pkgs.eza;
    # The launcher's handler runs on its own stack: no program needs the
    # old signal-stack preload any more.
    assert builtins.all (name: !(home.pkgs.${name} ? nixppSignalStackPrograms)) [
      "bat"
      "eza"
      "fd"
      "ripgrep"
      "rbw"
      "rworker"
      "zoxide"
    ];
    assert c.nix.settings.max-jobs == 0;
    assert c.nix.settings.builders-use-substitutes;
    assert builtins.elem c.nix.package c.home.packages;
    assert c.nix.package == home.pkgs.nix || !(builtins.elem home.pkgs.nix c.home.packages);
    assert c.nix.registry.nixpkgs.to.type == "path";
    assert
      c.nix.registry.termuxPkgs.to == {
        type = "path";
        path = toString inputs.termuxpp.outPath;
      };
    assert c.nix.nixPath == [ "nixpkgs=${c.nix.registry.nixpkgs.to.path}" ];
    assert builtins.any (p: (p.pname or "") == "iputils") c.home.packages;
    assert c.home.sessionVariables.NIX_CONF_DIR == "/home/pschmitt/.config/nix";
    assert c.programs.zsh.enable;
    assert c.programs.zsh.dotDir == "/home/pschmitt/.config/zsh";
    # ZDOTDIR comes from the guest /etc/zshenv (mk-system.nix), not ~/.zshenv.
    assert !c.home.file.".zshenv".enable;
    assert c.dotfiles.zsh.nixShell.default;
    # No systemd, NixOS system or desktop session on the phones: their local
    # zsh topics are not shipped (programs.zsh.localConfig.excludeTopics drops
    # them from the plugin bundle and the function tree).
    assert builtins.all (topic: builtins.elem topic c.programs.zsh.localConfig.excludeTopics) [
      "bootctl"
      "hyprland"
      "journald"
      "nixos"
      "systemd"
      "udev"
      "wayland"
    ];
    assert builtins.all (name: builtins.elem name configFiles) [
      "zsh/functions"
      "zsh/plugins/local"
      "zsh/plugins/local.zsh"
    ];
    assert c.programs.nixvim.enable;
    assert c.programs.nixvim.lsp.servers.nixd.enable;
    assert !c.programs.nixvim.lsp.servers.nil_ls.enable;
    assert builtins.any (p: (p.pname or "") == "statix") c.programs.nixvim.extraPackages;
    assert c.programs.zsh.package.stdenv.hostPlatform.system == "aarch64-linux";
    assert !c.programs.tmux.enable;
    assert
      c.xdg.configFile."tmux/local.conf".text == ''
        set -g default-shell ${home.pkgs.zsh}/bin/zsh
      '';
    assert c.xdg.configFile."tmux/plugins-nix.conf".text != "";
    assert c.systemd.user.startServices == false;
    assert c.home.sessionVariables.HOST == hostname;
    assert c.dotfiles.promptColor == expectedColor;
    assert builtins.all (p: p.stdenv.hostPlatform.system == "aarch64-linux") c.home.packages;
    {
      inherit hostname;
      activation = home.activationPackage.drvPath;
      shell = "${home.pkgs.zsh}/bin/zsh";
      packageCount = builtins.length c.home.packages;
    };
in
builtins.mapAttrs check systems
