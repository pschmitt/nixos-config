# homelab-server — shared infra baseline for the fnuc and lrz home servers
# (two different machines: an Intel NUC and a ThinkCentre).
# Only what's genuinely identical between the two host configs lives here;
# host-specific values (network interfaces, VM staging vs. production,
# backup/migration state) stay in hosts/fnuc/ and hosts/lrz/.
{
  config,
  inputs,
  lib,
  ...
}:
{
  imports = [
    ../interactive-server
    ../../features/desktop/linger.nix

    ../../../services/syslog-server.nix
    ../../../services/luks-ssh-unlock/fleet.nix
    ../../../services/luks-ssh-unlock/push-client.nix
    (inputs.nixos-config-private.outPath + "/services/luks-ssh-unlock-push-home.nix")
    ../../../services/smokeping.nix
    ../../../services/reolink-ftp.nix
    ../../../services/web-vnc-console.nix
    ../../../services/kmscon.nix
    ../../../services/kvm-usb.nix
    ../../../services/monarchctl.nix
    ../../../services/nfs/nfs-server.nix
    ./cli-tools.nix
    ./nix.nix
    ./smartd.nix
    ./ssh-clipboard.nix
  ];

  home-manager.users.${config.mainUser.username}.imports = [
    ../../../home-manager/services/notify-send-osc.nix
  ];

  # Always-on servers must never power themselves off.
  home-manager.users.${config.mainUser.username}.programs.zsh.yupngo.enable = false;

  services = {
    # Homelab servers are pets (hardware.cattle below): a non-ephemeral
    # NetBird peer, since ephemeral peers vanish when offline.
    netbird.setupKeyName = "homelab";
    fwupd.enable = true;
    kvm-usb-passthrough.enable = true;

    # Placement label for browser-daemon (fnuc and lrz).
    browser-daemon.nodeGroups = [ "homelab" ];
    kmscon.config."dpms-timeout" = 0;

    nfsExports = {
      enable = true;
      basePath = "/mnt";
      exports = [ "sda1" ];
      allowedIps =
        lib.optional (config.networking.homeLan.cidr != null) config.networking.homeLan.cidr
        ++ [
          "100.64.0.0/10"
        ];
      exportOptions = "rw,sync,nohide,insecure,no_subtree_check,no_root_squash,anonuid=1000,anongid=1000";
    };
  };

  # Never export the underlying root filesystem if the SATA mount is missing.
  systemd.services.nfs-server = {
    unitConfig.RequiresMountsFor = [ "/mnt/sda1" ];
    bindsTo = [ "mnt-sda1.mount" ];
    after = [ "mnt-sda1.mount" ];
  };

  hardware = {
    biosBoot = false;
    kvmGuest = false;
    cattle = false;
  };

  # Auto-unlock the encrypted data disk using the key installed on the root
  # filesystem by the initrd SSH-unlock preparation.
  boot.initrd.luks.devices.data-encrypted = {
    keyFile = lib.mkForce "/sysroot/etc/crypttab.d/keyfiles/data";
  };
}
