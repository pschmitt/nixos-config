# Hermes itself and the wrappers it runs. Not a module: import it as
# `import ./packages.nix { inherit config inputs lib pkgs; }`.
{
  config,
  inputs,
  lib,
  pkgs,
}:
let
  inherit (import ./common.nix { inherit config; }) ghConfigRoot;
in
rec {
  # Upstream's flake never passes `version` to nix/hermes-agent.nix, so the
  # install stamp reports baseVersion "0.0.0" and every plugin gated by
  # `requires_hermes` (e.g. the homeassistant plugin, which left core) refuses
  # to install: "requires hermes >=0.21.5, running 0.0.0". Stamp the latest
  # release tag reachable from the locked hermes-agent rev; bump it alongside
  # the flake input.
  hermesVersion = "1.0.0";
  # Hermes applies a patch for patchelf 0.19.2 to its pinned binaries. Nixpkgs
  # currently supplies 0.15.2, where that patch does not apply. Remove when
  # Hermes handles the selected patchelf version itself. Reviewed 2026-11-10
  # at Nixpkgs f4a03c008967841f2a0b3cb7c436fc6fc31671f6; Node and npm start.
  hermesPatchelf = pkgs.patchelf.overrideAttrs (_: {
    version = "0.19.2";
    src = pkgs.fetchurl {
      url = "https://github.com/NixOS/patchelf/releases/download/0.19.2/patchelf-0.19.2.tar.bz2";
      hash = "sha256-1K2aTlxongkRnOLzCpSw6LT5jHhZASPqIWZeNMaSiAE=";
    };
  });
  hermesPmPackages = lib.filterAttrs (_: lib.isDerivation) (
    pkgs.callPackage (inputs.hermes-agent + "/nix/pm-packages.nix") { patchelf = hermesPatchelf; }
  );
  ghBrknLol = pkgs.writeShellScriptBin "gh-brkn-lol" ''
    export GH_CONFIG_DIR="${ghConfigRoot}/gh-brkn-lol"
    export GH_TOKEN="''${GH_BRKN_LOL_TOKEN:?GH_BRKN_LOL_TOKEN is not set}"
    exec ${pkgs.gh}/bin/gh "$@"
  '';
  ghPschmitt = pkgs.writeShellScriptBin "gh-pschmitt" ''
    export GH_CONFIG_DIR="${ghConfigRoot}/pschmitt"
    export GH_TOKEN="''${GH_PSCHMITT_TOKEN:?GH_PSCHMITT_TOKEN is not set}"
    exec ${pkgs.gh}/bin/gh "$@"
  '';

  # Import every agentskills.io-compatible shared skill. This keeps Hermes in
  # sync with Home Manager without an ever-growing per-skill mapping here.
  sharedSkillsPath = ../../home-manager/devel/skills;
  hermesSkills = pkgs.linkFarm "hermes-skills" (
    lib.mapAttrsToList
      (name: _: {
        inherit name;
        path = sharedSkillsPath + "/${name}";
      })
      (
        lib.filterAttrs (
          name: type: type == "directory" && builtins.pathExists (sharedSkillsPath + "/${name}/SKILL.md")
        ) (builtins.readDir sharedSkillsPath)
      )
    ++ [
      {
        name = "todoist-cli";
        path = "${pkgs.todoist-cli}/share/skills/todoist-cli/todoist-cli";
      }
    ]
  );

  # Home Assistant left core for the official catalog plugin. Hermes' own
  # `plugins install`/`enable` runs a uv venv sync against the read-only
  # store path and fails, so install it declaratively. Pinned to the sha in
  # hermes-agent's plugin-catalog/homeassistant.yaml.
  hermesHaPlugin = pkgs.runCommandLocal "homeassistant" {
    src = pkgs.fetchFromGitHub {
      owner = "NousResearch";
      repo = "hermes-official-plugins";
      rev = "f814c83d070944b376f16b20379867d64cef3d4b"; # homeassistant 2.0.4
      hash = "sha256-dbXHAJ8ooxQgj1XcIiihYwFFH+7xceRrYj5l/RpDzjo=";
    };
  } ''cp -r "$src/homeassistant" "$out"'';

  hermesNixosApply = pkgs.writeShellApplication {
    name = "hermes-nixos-apply";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ../scripts/hermes-nixos-apply.sh;
  };
  hermesNixosInit = pkgs.writeShellApplication {
    name = "hermes-nixos-init";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      ghBrknLol
    ];
    text = builtins.readFile ../scripts/hermes-nixos-init.sh;
  };
  hermesMountHa = pkgs.writeShellApplication {
    name = "hermes-mount-ha";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      exec systemctl start --no-block mnt-ha.mount
      # vim: set ft=sh et ts=2 sw=2 :
    '';
  };
}
