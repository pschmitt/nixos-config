# The only privileged operations open to Hermes: starting these two units. No
# sudo, since hermes-agent runs with NoNewPrivileges, and nothing that runs or
# installs files Hermes can edit: that would make it root.
{ config, ... }:
{
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        subject.user == "${config.services.hermes-agent.user}" &&
        action.lookup("verb") == "start" &&
        ["nixos-upgrade.service", "mnt-ha.mount"].indexOf(action.lookup("unit")) >= 0
      ) {
        return polkit.Result.YES;
      }
    });
  '';
}
