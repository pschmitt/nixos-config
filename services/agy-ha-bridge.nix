{ config, pkgs, ... }:
let
  agyHaBridge = pkgs.writers.writePython3Bin "agy-ha-bridge" {
    libraries = [ pkgs.python3Packages.paho-mqtt ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./scripts/agy-ha-bridge.py);
in
{
  # Publishes Antigravity quotas from the official `agy usage --json` to Home
  # Assistant via MQTT discovery. Shares the MQTT credentials of the Codex
  # bridge (services/codex-ha-bridge.nix).
  systemd.user.services.agy-ha-bridge = {
    Unit = {
      Description = "Antigravity usage Home Assistant MQTT bridge";
      After = [ "network-online.target" ];
    };
    Service = {
      ExecStart = "${agyHaBridge}/bin/agy-ha-bridge";
      Environment = [
        "AGY_BIN=${config.programs.antigravity-cli.package}/bin/agy"
        "AGY_POLL_SECONDS=300"
      ];
      EnvironmentFile = [ config.sops.secrets."codex-ha-bridge/env".path ];
      Restart = "always";
      RestartSec = "30s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
