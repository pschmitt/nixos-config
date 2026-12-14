# Nix flake template for a Home Assistant integration

Replace `DOMAIN`, `NAME` and `OWNER/REPO`. Keep `lib.licenses.<id>` in step
with `LICENSE` (leave `license` out when there is none).

`nix/package.nix`:

```nix
{
  lib,
  buildHomeAssistantComponent,
  home-assistant, # only when there are dependencies
}:
let
  manifest = lib.importJSON ../custom_components/DOMAIN/manifest.json;
  inherit (home-assistant) python3Packages;
in
buildHomeAssistantComponent {
  owner = "pschmitt";
  domain = "DOMAIN";
  inherit (manifest) version;

  src = lib.fileset.toSource {
    root = ../.;
    fileset = ../custom_components;
  };

  # One entry per manifest requirement.
  dependencies = [ python3Packages.asyncssh ];

  meta = {
    description = "Home Assistant custom component: NAME";
    homepage = "https://github.com/OWNER/REPO";
    changelog = "https://github.com/OWNER/REPO/releases";
    license = lib.licenses.gpl3Only;
    platforms = lib.platforms.linux;
  };
}
```

`flake.nix`:

```nix
{
  description = "Home Assistant custom component: NAME";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];
    in
    {
      # pkgs.home-assistant-custom-components.DOMAIN
      overlays.default = final: prev: {
        home-assistant-custom-components = prev.home-assistant-custom-components // {
          DOMAIN = final.callPackage ./nix/package.nix { };
        };
      };

      packages = forAllSystems (system: {
        DOMAIN = nixpkgs.legacyPackages.${system}.callPackage ./nix/package.nix { };
        default = self.packages.${system}.DOMAIN;
      });

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}
```

A requirement that is not in nixpkgs but comes from another flake (for
example `browser-daemon-client`) is an input: call that flake's package file
with Home Assistant's Python,
`pkgs.home-assistant.python3Packages.callPackage "${browser-daemon}/nix/python-client.nix" { }`,
pass it to `nix/package.nix`, and add `ignoreVersionRequirement` for it when
the manifest pins an exact version the input may not match.

`.github/logo.png`: `ln -s ../custom_components/DOMAIN/brand/icon.png .github/logo.png`.
