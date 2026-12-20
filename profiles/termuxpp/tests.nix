{ systems, ... }:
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
    # Our wiring: both sops layers carry secrets (termuxpp's nixpp-guest
    # check covers their mount points and behavior).
    assert c.home.activation ? sops-nix;
    assert system.system.build.secretsActivation != null;
    assert builtins.all (p: builtins.elem p c.home.packages) [
      home.pkgs.openstackclient-full
      home.pkgs.kubectl
      home.pkgs.kubernetes-helm
      home.pkgs.opentofu
      home.pkgs.ansible
    ];
    assert builtins.elem home.pkgs.jc c.home.packages;
    # The kubeconfigs and clouds.yaml come from the credsync bundles.
    assert c.programs.credsync.jobs ? kubeconfig-sync;
    assert c.programs.credsync.jobs ? openstack-clouds;
    assert c.nixpp.androidBridge.enable;
    assert c.nixpp.lifecycle.enable;
    assert c.programs.home-manager.enable;
    assert c.nixpp.rworker.enable;
    assert c.nixpp.rworker.controller != null;
    # px5 has no cache credentials yet: no upgrade cache.
    assert
      c.nixpp.upgradeCache == null
      || c.nixpp.rworker.awsCredentialsFile == c.nixpp.upgradeCache.credentials_file;
    assert c.nixpp.rworker.system == "aarch64-linux";
    assert builtins.elem c.programs.eza.package c.home.packages;
    assert c.programs.eza.package == home.pkgs.eza;
    assert c.nix.settings.max-jobs == 0;
    assert c.nix.settings.builders-use-substitutes;
    assert builtins.elem c.nix.package c.home.packages;
    assert builtins.any (p: (p.pname or "") == "iputils") c.home.packages;
    assert c.home.sessionVariables.NIX_CONF_DIR == "/home/pschmitt/.config/nix";
    assert c.programs.zsh.enable;
    assert c.programs.zsh.dotDir == "/home/pschmitt/.config/zsh";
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
    assert !c.programs.tmux.enable;
    assert
      c.xdg.configFile."tmux/local.conf".text == ''
        set -g default-shell ${home.pkgs.zsh}/bin/zsh
      '';
    assert c.xdg.configFile."tmux/plugins-nix.conf".text != "";
    assert c.systemd.user.startServices == false;
    assert c.home.sessionVariables.HOST == hostname;
    assert c.dotfiles.promptColor == expectedColor;
    {
      inherit hostname;
      activation = home.activationPackage.drvPath;
      shell = "${home.pkgs.zsh}/bin/zsh";
      packageCount = builtins.length c.home.packages;
    };
in
builtins.mapAttrs check systems
