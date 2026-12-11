# Scripts other apps run through TermuxPP's intents receiver: a broadcast
# (Home Assistant's command_broadcast_intent) names one of them in its
# tpp_script extra and must carry the phone's token
# (~/.config/termuxpp/intents.token, from SOPS in the host profile). Extras
# arrive as TPP_INTENT_EXTRA_<KEY>. They replace the former Tasker intents.
{ lib, pkgs, ... }:
let
  intent =
    name: runtimeInputs: text:
    lib.getExe (
      pkgs.writeShellApplication {
        name = "termuxpp-intent-${name}";
        inherit runtimeInputs text;
      }
    );
  scripts = {
    # Start or stop the guest's runit sshd (extra action: start|stop|restart).
    sshd = intent "sshd" [ ] ''
      action="''${TPP_INTENT_EXTRA_ACTION:-}"
      case "$action" in
        start|stop|restart)
          exec /run/current-system/sw/bin/svc "$action" sshd
          ;;
        *)
          echo "sshd: unknown action '$action'" >&2
          exit 2
          ;;
      esac
    '';

    # Wireless debugging on or off (extra action: on|off). Root first (the
    # guest's su hands off to the device's su), else Shizuku's shell (rish);
    # both come from the guest profile. Android then picks a port, the zsh
    # helpers scan for it. Replaces Tasker's "Wireless ADB" tasks.
    adb-wireless = intent "adb-wireless" [ pkgs.coreutils ] ''
      case "''${TPP_INTENT_EXTRA_ACTION:-}" in
        on) value=1 ;;
        off) value=0 ;;
        *)
          echo "adb-wireless: action must be on or off" >&2
          exit 2
          ;;
      esac
      cmd="settings put global adb_wifi_enabled $value"
      if command -v su > /dev/null && timeout 15 su -c true > /dev/null 2>&1
      then
        exec su -c "$cmd"
      elif command -v rish > /dev/null
      then
        exec rish -c "$cmd"
      fi
      echo "adb-wireless: neither root (su) nor Shizuku (rish) is available" >&2
      exit 1
    '';

    # tpp comes from the guest profile (the login PATH).
    clipboard-set = intent "clipboard-set" [ ] ''
      printf '%s' "''${TPP_INTENT_EXTRA_TEXT:?extra text is missing}" | tpp clipboard set
    '';

    clipboard-set-image = intent "clipboard-set-image" [ pkgs.curl ] ''
      curl -fsSL --max-time 60 "''${TPP_INTENT_EXTRA_URL:?extra url is missing}" |
        tpp clipboard set --image
    '';

    toast = intent "toast" [ ] ''
      tpp toast "''${TPP_INTENT_EXTRA_TEXT:?extra text is missing}"
    '';

    # Ask the app to stop all shells and itself (RunCommandService's KILL,
    # which the Tasker plug-in's "Kill TermuxPP" sent). tpp-am (guest profile)
    # sends it as the app.
    termuxpp-exit = intent "termuxpp-exit" [ ] ''
      exec tpp-am startservice \
        -n dev.pschmitt.termux/com.termux.app.RunCommandService \
        -a dev.pschmitt.termux.KILL
    '';
    # Delivering any intent starts a killed app process and its service, and
    # the guest services marked "start on boot" come up with it: nothing to do.
    termuxpp-start = intent "termuxpp-start" [ ] ''
      exit 0
    '';
    # Kills the app like termuxpp-exit; the app then relaunches its main
    # activity (in the foreground) through an alarm about 1.5 s later.
    termuxpp-restart = intent "termuxpp-restart" [ ] ''
      exec tpp-am startservice \
        -n dev.pschmitt.termux/com.termux.app.RunCommandService \
        -a dev.pschmitt.termux.KILL \
        --ez dev.pschmitt.termux.KILL_RESTART true
    '';

    # The update outlives the receiver's 600 s timeout: detach it. It reports
    # failures itself.
    nightly-update = intent "nightly-update" [ pkgs.util-linux ] ''
      setsid -f "$HOME/.nix-profile/bin/termuxpp-nightly-update" "$@" \
        > /dev/null 2>&1 < /dev/null
    '';
  };
in
{
  xdg.configFile = lib.mapAttrs' (
    name: exe: lib.nameValuePair "termuxpp/intents/${name}" { source = exe; }
  ) scripts;
}
