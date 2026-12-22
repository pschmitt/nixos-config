# Spoofoogle (https://github.com/bskrobek/spoofoogle): local voice server for
# the Google Home Mini speakers, on trial. Its installer expects Debian, so the
# container's root filesystem is imperative and only the unit is declared here.
# State (speaker credentials, AI login) lives in it, under the /var/lib backup.
#
# To recreate it: debootstrap trixie into /var/lib/machines/spoofoogle (with
# systemd-resolved, dbus, sudo, git and python3), enable systemd-networkd, then
# run install.sh from the Spoofoogle checkout as the unprivileged user "spoof".
#
# Casting from HA (TTS) needs the Cast player served locally: run
# app/cache_cast_receiver.py as "spoof", copy app/cast_receiver_cache into each
# runtime/device_bootstrap/<id>/ (new speakers too), then run
# /home/spoof/patch-cast.py (again after update.sh) and restart
# mini-device-manager. The patch also lets the speakers launch the Music
# Assistant and Sendspin cast apps: it answers their app lookup (which must be
# protobuf, they refuse JSON with NOT_FOUND), lets them reach GitHub Pages, which
# hosts both apps, and serves the Shaka Player library (the Sendspin app quits
# without it).
_:
let
  name = "spoofoogle";
in
{
  systemd = {
    # It needs its own address on the speakers' L2 network.
    nspawn.${name} = {
      settings = {
        Exec = {
          Boot = true;
          LinkJournal = "no";
          # The root filesystem is owned by the host's root.
          PrivateUsers = false;
          ResolvConf = "off";
        };
        Network.Bridge = "hass-br0";
      };
    };

    services."systemd-nspawn@${name}" = {
      overrideStrategy = "asDropin";
      wantedBy = [ "machines.target" ];
      unitConfig.ConditionPathIsDirectory = "/var/lib/machines/${name}";
    };

    targets.machines.wantedBy = [ "multi-user.target" ];
  };
}
