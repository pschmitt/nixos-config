{ inputs, ... }:
{
  # This one brings our custom packages from the 'pkgs' directory
  additions =
    final: _prev:
    let
      customPackages = import ../pkgs {
        pkgs = final;
        inherit inputs;
      };
    in
    customPackages
    // {
      # Include luks-ssh-unlock from the flake
      luks-ssh-unlock = inputs.luks-ssh-unlock.packages.${final.stdenv.hostPlatform.system}.default;
    };

  # Local package integrations and temporary upstream fixes.
  modifications =
    final: prev:
    (import ./go-task.nix { inherit final prev; })
    // (import ./rbw.nix { inherit inputs final prev; })
    // (import ./wireguard-tools.nix { inherit final prev; })
    // (import ./pytr.nix { inherit prev; })
    // (import ./hotfixes/default.nix { inherit final prev; })
    // (import ./noctalia.nix { inherit inputs final prev; })
    // (import ./zsh-completions.nix { inherit inputs final prev; });

  # nixpkgs master, accessible through 'pkgs.master'
  master-packages = final: _prev: {
    stable = import inputs.nixpkgs-stable {
      inherit (final.stdenv.hostPlatform) system;
      config.allowUnfree = true;
    };

    master = import inputs.nixpkgs-master {
      inherit (final.stdenv.hostPlatform) system;
      overlays = [
        (_final: prev: import ./hotfixes/onnxruntime.nix { inherit prev; })
        (_final: prev: import ./hotfixes/kitty.nix { inherit prev; })
        (_final: prev: import ./kitty.nix { inherit prev; })
      ];
      config = {
        allowUnfree = true;
        permittedInsecurePackages = final.config.permittedInsecurePackages or [ ];
      };
    };
  };

  flakes =
    final: _prev:
    let
      libMozilla = import (inputs.firefox-addons + "/../../lib/mozilla.nix") { inherit (final) lib; };
      buildMozillaXpiAddon = libMozilla.mkBuildMozillaXpiAddon { inherit (final) fetchurl stdenv; };
    in
    {
      firefox-addons =
        (import inputs.firefox-addons {
          inherit buildMozillaXpiAddon;
          inherit (final) fetchurl lib stdenv;
        })
        // {
          # Not (yet) in rycee's firefox-addons
          dont-unload-pinned-tabs = buildMozillaXpiAddon {
            pname = "dont-unload-pinned-tabs";
            version = "1.0.1";
            addonId = "dont-unload-pinned-tabs@jwueller";
            url = "https://addons.mozilla.org/firefox/downloads/file/5164537/dont_unload_pinned_tabs-1.0.1.xpi";
            sha256 = "sha256-9WNnJraXHuG8ApLQ22UlAwXrIVnEWbjkrcbA1kkAzjg=";
            meta = {
              homepage = "https://github.com/jwueller/Firefox-DontUnloadPinnedTabs";
              description = "Stops Firefox from unloading (discarding) pinned tabs under low memory";
              license = final.lib.licenses.mpl20;
              platforms = final.lib.platforms.all;
            };
          };
        };
    };

  llm-agents = inputs.llm-agents.overlays.shared-nixpkgs;

  old-packages = final: _prev: {
    kubectl-123 = import inputs.nixpkgs-kubectl-123 { inherit (final.stdenv.hostPlatform) system; };
    terraform-157 = import inputs.nixpkgs-terraform-157 { inherit (final.stdenv.hostPlatform) system; };
  };
}
