{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.kvm-usb-passthrough;

  # Virt-hotplug helper script
  virtHotplug = pkgs.writeShellScriptBin "virt-hotplug" (builtins.readFile ./scripts/virt-hotplug.sh);

  mkBashAssocArray =
    name: attrs:
    let
      entries = lib.mapAttrsToList (k: v: "  [${k}]=\"${v}\"") attrs;
    in
    "declare -A ${name}=(\n${lib.concatStringsSep "\n" entries}\n)";

  ensurePassthrough = pkgs.writeShellApplication {
    name = "kvm-usb-ensure-passthrough";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
      pkgs.libvirt
      # udevadm
      pkgs.systemd
      pkgs.yq-go
    ];
    excludeShellChecks = [
      "SC2294"
      # kvm-usb-lib.sh is shared; not every helper is used by every tool
      "SC2329"
    ];
    text = ''
      ${mkBashAssocArray "USB_DEVICES" cfg.devices}
      ${mkBashAssocArray "MANUFACTURERS" cfg.manufacturers}
      ${mkBashAssocArray "CALLBACKS" cfg.callbacks}

      VIRSH_DOMAIN="''${VIRSH_DOMAIN:-${cfg.domain}}"
      SLEEP_INTERVAL="''${SLEEP_INTERVAL:-${toString cfg.checkInterval}}"

      export LIBVIRT_DEFAULT_URI="''${LIBVIRT_DEFAULT_URI:-qemu:///system}"

      ${builtins.readFile ./scripts/kvm-usb-lib.sh}
      ${builtins.readFile ./scripts/kvm-usb-passthrough-logic.sh}
    '';
  };

  kvmUsbReplug = pkgs.writeShellApplication {
    name = "kvm-usb-replug";
    runtimeInputs = [
      pkgs.fzf
      pkgs.gawk
      pkgs.gnugrep
      pkgs.jq
      pkgs.libvirt
      pkgs.usbutils
      pkgs.yq-go
    ];
    # kvm-usb-lib.sh is shared; not every helper is used by every tool
    excludeShellChecks = [ "SC2329" ];
    text = ''
      ${mkBashAssocArray "USB_DEVICES" cfg.devices}
      ${mkBashAssocArray "MANUFACTURERS" cfg.manufacturers}

      ${builtins.readFile ./scripts/kvm-usb-lib.sh}

      usage() {
        echo "Usage: $0 [-h|--help] [-d|--domain DOMAIN] [vendor:product...]" >&2
        echo "With no device IDs and an interactive terminal, an fzf picker is shown." >&2
        exit 2
      }

      help() {
        echo "Usage: $0 [-h|--help] [-d|--domain DOMAIN] [vendor:product...]"
        echo ""
        echo "Re-plug USB device(s) passed through to the ${cfg.domain} KVM domain."
        echo "With no device IDs and an interactive terminal, an fzf picker is shown."
        echo ""
        echo "Options:"
        echo "  -h, --help            Show this help"
        echo "  -d, --domain DOMAIN   KVM domain name (default: ${cfg.domain})"
      }

      VIRSH_DOMAIN="''${VIRSH_DOMAIN:-${cfg.domain}}"

      while [[ $# -gt 0 ]]; do
        case "$1" in
          -h | --help)
            help
            exit 0
            ;;
          -d | --domain)
            VIRSH_DOMAIN="$2"
            shift 2
            ;;
          --)
            shift
            break
            ;;
          -*)
            echo "Unknown option: $1" >&2
            usage
            ;;
          *)
            break
            ;;
        esac
      done

      if [[ $# -eq 0 ]]; then
        if [[ -t 0 ]]; then
          mapfile -t args < <(
            lsusb \
              | awk '{id=$6; name=substr($0, index($0,$7)); printf "%-13s  %s\n", id, name}' \
              | fzf --multi \
                --prompt="Select USB devices to replug > " \
                --preview='lsusb -v -d {1} 2>/dev/null' \
                --preview-window='right:60%:wrap' \
                | awk '{print $1}' \
              || true
          )
          [[ ''${#args[@]} -eq 0 ]] && exit 0
          set -- "''${args[@]}"
        else
          usage
        fi
      fi

      export LIBVIRT_DEFAULT_URI="''${LIBVIRT_DEFAULT_URI:-qemu:///system}"

      rc=0
      for usb_id in "$@"; do
        replug_id "$usb_id" || rc=$?
      done
      exit "$rc"
    '';
  };

  mkReplugScript =
    name: id:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [ kvmUsbReplug ];
      text = ''
        case "''${1:-}" in
          -h | --help)
            echo "Usage: $0 [-h|--help] [-d|--domain DOMAIN]"
            echo ""
            echo "Re-plug USB device ${id} passed through to the ${cfg.domain} KVM domain."
            exit 0
            ;;
        esac
        exec kvm-usb-replug "$@" ${id}
      '';
    };

  replugCoral = pkgs.writeShellApplication {
    name = "kvm-usb-replug-coral";
    runtimeInputs = [ kvmUsbReplug ];
    text = ''
      case "''${1:-}" in
        -h | --help)
          echo "Usage: $0 [-h|--help] [-d|--domain DOMAIN]"
          echo ""
          echo "Re-plug Google Coral USB device (tries both USB IDs: 1a6e:089a and 18d1:9302)."
          exit 0
          ;;
      esac
      kvm-usb-replug "$@" 1a6e:089a || true
      kvm-usb-replug "$@" 18d1:9302 || true
    '';
  };

  replugUps = mkReplugScript "kvm-usb-replug-ups" "0463:ffff";
  replugSonoffDongle = mkReplugScript "kvm-usb-replug-sonoff-dongle" "1a86:55d4";
  replugZbt2 = mkReplugScript "kvm-usb-replug-zbt2" "303a:831a";
  replugZwa2 = mkReplugScript "kvm-usb-replug-zwa2" "303a:4001";
  replugAisSdr = mkReplugScript "kvm-usb-replug-ais-sdr" "0bda:2832";
in
{
  config = lib.mkIf cfg.enable {
    # The AIS SDR belongs to the VM: without this the host's DVB driver binds
    # it on every re-enumeration before the passthrough takes it back.
    boot.blacklistedKernelModules = lib.optionals (
      lib.elem "0bda:2838" (lib.attrValues cfg.devices)
      || lib.elem "0bda:2832" (lib.attrValues cfg.devices)
    ) [ "dvb_usb_rtl28xxu" ];

    environment.systemPackages = [
      virtHotplug
      ensurePassthrough
      kvmUsbReplug
      replugCoral
      replugUps
      replugSonoffDongle
      replugZbt2
      replugZwa2
      replugAisSdr
    ];

    systemd.services.kvm-usb-passthrough = {
      description = "Home Assistant KVM USB Passthrough Watchdog";
      wantedBy = [ "multi-user.target" ];
      after = [ "libvirtd.service" ];
      wants = [ "libvirtd.service" ];
      serviceConfig = {
        ExecStart = "${ensurePassthrough}/bin/kvm-usb-ensure-passthrough --loop";
        Restart = "always";
        RestartSec = "30s";
      };
    };
  };
}
