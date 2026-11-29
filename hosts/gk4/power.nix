{
  config,
  pkgs,
  ...
}:
let
  gpdFanCurve = pkgs.writeShellApplication {
    name = "gpd-fan-curve";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./scripts/gpd-fan-curve.sh;
  };
  ryzenadjTdp = pkgs.writeShellApplication {
    name = "ryzenadj-tdp";
    runtimeInputs = [ pkgs.ryzenadj ];
    text = builtins.readFile ./scripts/ryzenadj-tdp.sh;
  };
  gpdPowerctl = pkgs.writeShellApplication {
    name = "gpd-powerctl";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.power-profiles-daemon
      pkgs.systemd
      ryzenadjTdp
    ];
    text = builtins.readFile ./scripts/gpd-powerctl.sh;
  };
in
{
  # Lid-close suspend failed to resume in S3 and resumed successfully in s2idle.
  systemd.sleep.settings.Sleep.MemorySleepMode = "s2idle";

  # Expose the AMD SMU so ryzenadj can adjust the HX 370 power limits.
  boot = {
    # Signal when the x86 wake trampoline runs during S3 debugging.
    kernelParams = [ "acpi_sleep=s3_beep" ];
    extraModulePackages = [
      config.boot.kernelPackages.ryzen-smu
    ];
    kernelModules = [ "ryzen_smu" ];
  };

  environment.systemPackages = [
    gpdFanCurve
    gpdPowerctl
    pkgs.ryzenadj
    ryzenadjTdp
  ];

  systemd.services.gpd-fan-curve = {
    description = "Temperature-dependent GPD Pocket 4 fan control";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" ];
    serviceConfig = {
      ExecStart = "${gpdFanCurve}/bin/gpd-fan-curve";
      ExecStopPost = "${gpdFanCurve}/bin/gpd-fan-curve --safe";
      Restart = "always";
      RestartSec = "5s";
    };
  };

  # Re-enter manual curve control after firmware/kernel resume handling.
  powerManagement.resumeCommands = "systemctl restart gpd-fan-curve.service";

  services = {
    upower = {
      criticalPowerAction = "PowerOff";
      percentageCritical = 10;
      percentageAction = 5;
    };

    ppd-react = {
      tdp = {
        enable = true;
        command = "${ryzenadjTdp}/bin/ryzenadj-tdp";
      };
      defaults = {
        brightness = 30;
        connectedMinimumBrightness = 50;
      };
      profiles = {
        power-saver = {
          brightness = 15;
          tdp = 12;
          batteryTdp = 8;
        };
        balanced = {
          tdp = 14;
          batteryTdp = 10;
        };
        performance.tdp = 24;
      };
    };
  };

  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.policykit.exec") {
        if (
          (
            action.lookup("program") == "/run/current-system/sw/bin/ryzenadj-tdp" ||
            action.lookup("program") == "${ryzenadjTdp}/bin/ryzenadj-tdp"
          ) &&
          subject.user == "${config.mainUser.username}"
        ) {
          return polkit.Result.YES;
        }
      }
    });
  '';
}
