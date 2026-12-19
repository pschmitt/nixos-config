{ lib, ... }:
let
  defaultDevices = {
    eaton-ups = "0463:ffff";
    google-coral-1 = "1a6e:089a";
    google-coral-2 = "18d1:9302";
    zbt-2 = "303a:831a";
    zwa-2 = "303a:4001";
    zbdongle-e = "1a86:55d4";
    zwave-stick = "0658:0200";
    rfxtrx = "0403:6001";
    # The NESDR SMArt v5 enumerates with the generic RTL2832U ID when its
    # EEPROM is not read.
    ais-sdr = "0bda:2838";
    ais-sdr-generic = "0bda:2832";
  };
in
{
  options.services.kvm-usb-passthrough = {
    enable = lib.mkEnableOption "Home Assistant KVM USB passthrough watchdog";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "home-assistant";
      description = "Libvirt KVM domain name to attach USB devices to.";
    };

    checkInterval = lib.mkOption {
      type = lib.types.int;
      default = 300;
      description = ''
        Safety interval in seconds: a full passthrough check (one `virsh
        dumpxml`, one scan of the host USB devices) runs at least this often.
        The watchdog does not poll: it sleeps until udev reports a USB device
        change or libvirt reports a lifecycle event of the domain (started,
        resumed, restored, ...), debounces a burst of events into one wakeup
        and then compares a fingerprint of the host USB state (read from
        sysfs, no process is spawned) with the one of the last check that
        found everything in sync; only a change triggers a full check. This
        interval is the net for what the events could miss, such as a device
        detached behind the watchdog's back. While a device could not be
        attached, or after the watchdog attached or detached something, it
        checks again after 30 or 5 seconds instead.
      '';
    };

    devices = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = defaultDevices;
      description = "Attribute set of device name to vendor:product USB ID.";
    };

    manufacturers = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        # The FT232 vendor:product is shared by many gadgets (M5Stack, ...)
        rfxtrx = "RFXCOM";
      };
      description = ''
        Optional USB manufacturer string (sysfs `manufacturer`) per device
        name, to tell apart host devices that share a vendor:product ID.
      '';
    };

    callbacks = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Shell callbacks to execute after successful device attachment.";
    };
  };
}
