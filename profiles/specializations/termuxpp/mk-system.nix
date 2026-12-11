# Builds a TermuxPP host's nixpp guest system and its Home Manager
# configuration (home-manager.nix), as mkHost does for NixOS hosts
# (`termuxppHostConfigs` in flake.nix).
{ inputs }:
let
  pkgs = import inputs.nixpkgs {
    system = "aarch64-linux";
    config.allowUnfree = true;
    overlays = builtins.attrValues (import ../../../overlays { inherit inputs; }) ++ [
      (import ../../../overlays/termuxpp)
    ];
  };
  # The private lease settings, shared with the bootstrap's setup.conf.
  setup = import ./setup-values.nix {
    inherit (inputs.nixpkgs) lib;
    inherit inputs;
  };
in
hostname:
{
  systemModule ? ../../../hosts/${hostname}/system.nix,
  homeModule ? ../../../hosts/${hostname}/home.nix,
  extraModules ? [ ],
  ...
}:
import ../../../modules/nixpp/eval.nix {
  inherit inputs pkgs;
  specialArgs = { inherit hostname; };
  modules = [
    ../../../modules/main-user.nix
    (inputs.nixos-config-private.outPath + "/modules/main-user.nix")
    ./home-manager.nix
    ../../../modules/nixpp/adb-reverse-tunnel.nix
    ../../../modules/nixpp/ssh-client.nix
    ../../../modules/nixpp/sshd.nix
    systemModule
    (
      { config, ... }:
      {
        # The host's own Home Manager settings.
        home-manager.users.${config.mainUser.username}.imports = [ homeModule ];
      }
    )
    (
      { config, ... }:
      let
        home = config.home-manager.configuration.config;
        # TermuxPP's Android/AArch64 executables (runtime, seed, launcher,
        # rbw). Built on aarch64 Linux, where termuxpp links with nixpkgs'
        # clang against the NDK's Bionic sysroot: the whole guest system then
        # builds on native ARM builders, without x86_64 prerequisites.
        android = inputs.termuxpp.lib.nixpp.packagesFor inputs.nixpkgs.legacyPackages.aarch64-linux;
      in
      {
        networking.hostName = hostname;
        sops.defaultSopsFile = inputs.nixos-config-private.outPath + "/hosts/${hostname}/secrets.sops.yaml";
        user = {
          name = config.mainUser.username;
          home = toString config.mainUser.homeDirectory;
        };
        system = {
          stateVersion = "1";
          nativeNixpp = android.nixpp-runtime-termux;
          # Built like nativeNixpp, with the syscall stub at the address
          # of the host's runtime (system.launcherStub); the daemon only
          # installs a launcher that still runs when exec'd under the current
          # one's filter.
          nativeLauncher = android.nixpp-runtime-termux-seed.launcher.withStub config.system.launcherStub;
          # TermuxPP's own files in the native prefix. The seed must be the
          # one nativeNixpp was built with (its hash is compiled in).
          nativePrefix =
            let
              seed = "${android.nixpp-runtime-termux-seed}/share/nixpp";
              rbw = "${android.rbw-termux}";
              setupConf = import ./setup-config.nix {
                inherit pkgs;
                inherit inputs;
              };
            in
            [
              {
                path = "bin/rbw";
                source = "${rbw}/bin/rbw";
                mode = "0700";
              }
              {
                path = "bin/rbw-agent";
                source = "${rbw}/bin/rbw-agent";
                mode = "0700";
              }
              {
                path = "share/licenses/rbw/LICENSE";
                source = "${rbw}/share/licenses/rbw/LICENSE";
              }
              {
                path = "share/nixpp/launcher";
                source = "${seed}/launcher";
                mode = "0700";
              }
              {
                path = "share/nixpp/manifest.json";
                source = "${seed}/manifest.json";
              }
              {
                path = "share/nixpp/bootstrap-aarch64.zip";
                source = "${seed}/bootstrap-aarch64.zip";
              }
              {
                path = "bin/nixpp-setup";
                # Exactly the slim outer bootstrap's wrapper: the native
                # prefix has no bash, Android's shell runs it.
                source = "${pkgs.writeText "nixpp-setup" "#!/system/bin/sh\nexec nixpp setup \"$@\"\n"}";
                mode = "0700";
              }
              {
                path = "etc/nixpp/setup.conf";
                source = "${setupConf}";
                mode = "0600";
              }
            ];
          # The seed's static tools, so their fixes reach installed runtimes.
          bootstrapTools = {
            inherit (android.nixpp-runtime-termux-seed)
              busybox
              nix
              ;
          };
        };
        environment = {
          systemPackages = with pkgs; [
            bashInteractive
            coreutils
            home.nix.package
            openssh
            cacert
          ];
          etc = {
            # The guest zsh reads /etc/zshenv before any user file; point it at
            # the Home Manager dotDir so no ~/.zshenv is needed.
            "zshenv".text = ''
              # Sessions started before the move still export ~/.config/zsh-nix.
              [[ "''${ZDOTDIR:-}" == "$HOME/.config/zsh-nix" ]] && unset ZDOTDIR
              export ZDOTDIR="''${ZDOTDIR:-${home.programs.zsh.dotDir}}"
            '';
            "nixpp/upgrade.json".text = builtins.toJSON (
              {
                flake = "github:pschmitt/nixos-config/main";
                host = hostname;
                cache = home.nixpp.upgradeCache;
                # `nixpp upgrade --rworker` leases a native ARM runner
                # through the rworker controller with the phone's own key
                # (the cache credentials are the cache's, above). Phones
                # reach no OpenStack worker, so no other profile is listed.
                lease = {
                  inherit (setup.values) controller;
                  controller_host_key = setup.controllerHostKey;
                  owner = "${setup.values.user}@${hostname}";
                  key = "${config.user.home}/.ssh/id_ed25519";
                  profiles = [ "gh-aarch64" ];
                  ssh_inputs = setup.values.sshInputs or [ ];
                };
              }
              // inputs.nixpkgs.lib.optionalAttrs (config.system.homeManagerBackupExtension != null) {
                homeManagerBackupExtension = config.system.homeManagerBackupExtension;
              }
            );
            "termuxpp-release".text = ''
              ID=termuxpp
              RUNTIME=droid-nix
              XDG_RUNTIME_DIR_LAYOUT=run-user
              SYSTEM_STATE_VERSION=1
            '';
          };
        };
      }
    )
  ]
  ++ extraModules;
}
