{
  lib,
  pkgs,
  ...
}:
let
  dataDir = "/srv/taskwarrior/data/timew";
  listenPort = 53590;
  runUser = "timew-sync-server";
in
{
  users.users.${runUser} = {
    isSystemUser = true;
    group = runUser;
  };
  users.groups.${runUser} = { };

  systemd.tmpfiles.rules = [
    "d ${dataDir} 0750 ${runUser} ${runUser} - -"
    "d ${dataDir}/authorized_keys 0750 ${runUser} ${runUser} - -"
    "Z ${dataDir} 0750 ${runUser} ${runUser} - -"
  ];

  systemd.services.timew-sync-server = {
    description = "Timewarrior sync server";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      User = runUser;
      Group = runUser;
      DynamicUser = false;
      WorkingDirectory = dataDir;
      ExecStart = ''
        ${lib.getExe pkgs.timew-sync-server} start \
          --port ${toString listenPort} \
          --keys-location ${dataDir}/authorized_keys \
          --sqlite-db ${dataDir}/db.sqlite
      '';
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  services.monit.checks = {
    timew-sync-server = {
      type = "host";
      address = "127.0.0.1";
      group = "services";
      restartUnit = "timew-sync-server.service";
      conditions = ''
        if failed
          port ${toString listenPort}
          # TODO the next release (> 1.2.0) has a /api/health endpoint we can
          # use instead, it should respond with "OK" and a 200 status
          protocol http request "/api/sync" status 400
          with timeout 15 seconds
          for 3 cycles
        then restart
        if 3 restarts within 15 cycles then alert
      '';
    };
  };
}
