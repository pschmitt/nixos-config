# signal-cli daemon behind the gateway's Signal adapter.
{
  config,
  pkgs,
  ...
}:
let
  inherit (import ./common.nix { inherit config; }) signalCliPort;
  signalCliDataDir = "${config.services.hermes-agent.stateDir}/.signal-cli";
in
{
  services = {
    hermes-agent.settings = {
      # Signal is display_tier "low" (no message editing), which turns off
      # interim assistant messages, so replies only arrive at the end of the
      # turn. Send mid-turn text as it is produced; keep tool progress and
      # token streaming off (they would be permanent, noisy messages).
      display.platforms.signal.interim_assistant_messages = true;
    };

    monit.checks = {
      hermes-signal-cli = {
        type = "host";
        address = "127.0.0.1";
        group = "container-services";
        restartUnit = "signal-cli-daemon.service";
        conditions = ''
            with timeout 180 seconds
          if failed
            port ${toString signalCliPort}
            protocol http
            request "/api/v1/check"
            with timeout 90 seconds
          then restart
          if 5 restarts within 10 cycles then alert
        '';
      };
    };
  };

  systemd.services = {
    # signal-cli runs its own daemon (JSON-RPC over HTTP) that the gateway's
    # Signal adapter talks to; Hermes never calls the Signal servers
    # directly. Account registration/verification is a one-time interactive
    # step (needs a real SMS/voice code) run manually against the same data
    # dir.
    #
    # Bound to 0.0.0.0 rather than loopback-only so Home Assistant (reachable
    # only over the tailscale/netbird mesh, not roflnet) can also send
    # through this same bot account via its /api/v1/rpc JSON-RPC endpoint.
    # This is still not exposed publicly: tailscale0/nb-netbird-io are the
    # only interfaces in networking.firewall.trustedInterfaces (see
    # profiles/features/network/{tailscale,netbird}.nix), every other interface stays
    # behind the default-deny firewall.
    signal-cli-daemon = {
      description = "signal-cli JSON-RPC daemon for Hermes";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        User = config.services.hermes-agent.user;
        Group = config.services.hermes-agent.group;
        ExecStartPre = [
          "+${pkgs.coreutils}/bin/install -d -m 0700 -o ${config.services.hermes-agent.user} -g ${config.services.hermes-agent.group} ${signalCliDataDir}"
        ];
        # The bot's phone number is a secret (see hermes/signal/account), so
        # read it from the environment at runtime instead of baking it into
        # the unit.
        ExecStart = "${pkgs.bash}/bin/bash -c '${pkgs.signal-cli}/bin/signal-cli --scrub-log -a \"$SIGNAL_ACCOUNT\" -d ${signalCliDataDir} daemon --http 0.0.0.0:${toString signalCliPort} --receive-mode on-start'";
        EnvironmentFile = [ config.sops.templates."hermes/mcp.env".path ];
        Restart = "always";
        RestartSec = 5;
        UMask = "0077";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = false;
        # ReadWritePaths must point at a path that already exists on the host
        # when the unit's mount namespace is set up (before ExecStartPre
        # runs), so this targets the stateDir itself rather than the
        # not-yet-created .signal-cli subdirectory.
        ReadWritePaths = [ config.services.hermes-agent.stateDir ];
        PrivateTmp = true;
      };
    };

    hermes-agent = {
      after = [
        "signal-cli-daemon.service"
      ];
      wants = [
        "signal-cli-daemon.service"
      ];
    };
  };

  # signal-cli-daemon above binds 0.0.0.0 so Home Assistant can reach it over
  # the mesh, relying on tailscale0/nb-netbird-io being in
  # networking.firewall.trustedInterfaces (see
  # profiles/features/network/{tailscale,netbird}.nix) -- packets arriving on those
  # interfaces are accepted before this rule is ever reached. This host's
  # firewall uses the nftables backend (services/networking/firewall-nftables.nix),
  # where extraInputRules is appended to the input-allow chain, i.e. it only
  # ever sees new connections from non-trusted interfaces. Make the deny
  # explicit here rather than relying solely on signalCliPort never ending up
  # in allowedTCPPorts.
  networking.firewall.extraInputRules = ''
    tcp dport ${toString signalCliPort} drop
  '';
}
