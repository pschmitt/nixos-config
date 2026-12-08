#!/usr/bin/env bash
# shellcheck shell=bash
# USB_DEVICES, MANUFACTURERS, CALLBACKS, VIRSH_DOMAIN and SLEEP_INTERVAL are
# injected by the Nix wrapper — do not define them here.

# NOTE: The type of the hostdev node changes depending on whether one or
# multiple devices are attached (object vs array). yq has no if-then-else
# for this, so we use the conditional-update trick instead:
#   https://mikefarah.gitbook.io/yq/usage/tips-and-tricks#logic-without-if-elif-else
list_attached_usb_devices() {
    local domain="$1"
    virsh dumpxml --domain "$domain" |
        yq --input-format xml --output-format json |
        jq -er '[
            .domain.devices |
            if (.hostdev | type == "array") then .hostdev[] else .hostdev end |
            select(.["+@type"] == "usb").source |
            {
                "vendor": .vendor["+@id"],
                "product": .product["+@id"],
                "address": (
                    if .address then
                        "\(.address["+@bus"] | tonumber):\(.address["+@device"] | tonumber)"
                    else "-" end
                )
            }
        ]'
}

# Prints one "bus:device" line per hostdev entry of the domain that matches
# vendor:product ("-" when libvirt recorded no address).
attached_addresses() {
    list_attached_usb_devices "$1" |
        jq -r \
            --arg vendor "0x$2" \
            --arg product "0x$3" \
            '.[] | select(.vendor == $vendor and .product == $product).address'
}

# Prints one "bus:device" line per host device matching vendor:product and,
# when given, the manufacturer string (to tell apart devices that share a
# vendor:product, such as two FT232-based gadgets).
host_addresses() {
    local vendor="$1" model="$2" manufacturer="${3:-}" dev

    for dev in /sys/bus/usb/devices/*; do
        [[ -r "$dev/idVendor" ]] || continue
        [[ "$(<"$dev/idVendor")" == "$vendor" ]] || continue
        [[ "$(<"$dev/idProduct")" == "$model" ]] || continue
        if [[ -n "$manufacturer" ]]; then
            [[ -r "$dev/manufacturer" ]] || continue
            [[ "$(<"$dev/manufacturer")" == "$manufacturer" ]] || continue
        fi
        echo "$(<"$dev/busnum"):$(<"$dev/devnum")"
    done
}

# libvirt pins a hostdev to the bus/device address it had when it was
# attached. After a replug (or a hub reset) the device comes back with a new
# address, the domain XML still lists vendor:product, but the guest has lost
# the device. Returns 0 (attached), 1 (not attached) or 2 (stale address).
attachment_state() {
    local attached="$1" host="$2" addr

    [[ -z "$attached" ]] && return 1

    while IFS= read -r addr; do
        # No recorded address: nothing to compare, trust libvirt
        [[ "$addr" == "-" ]] && return 0
        grep -qxF "$addr" <<<"$host" && return 0
    done <<<"$attached"

    return 2
}

hostdev_xml() {
    local vendor="$1" model="$2" addr="$3"

    cat <<EOT
<hostdev mode='subsystem' type='usb' managed='yes'>
  <source>
    <vendor id='0x${vendor}'/>
    <product id='0x${model}'/>
    <address bus='${addr%%:*}' device='${addr#*:}'/>
  </source>
</hostdev>
EOT
}

# Detach the given stale entries, then attach the device at its current
# address. Addressing every hostdev explicitly keeps libvirt from refusing
# when several host devices share the vendor:product.
reattach_device() {
    local vendor="$1" model="$2" stale="$3" addr="$4" old

    if [[ -n "$stale" ]]; then
        while IFS= read -r old; do
            [[ "$old" == "-" ]] && continue
            echo "🔌 Detaching stale $vendor:$model at $old" >&2
            virsh detach-device --live "$VIRSH_DOMAIN" /dev/stdin \
                <<<"$(hostdev_xml "$vendor" "$model" "$old")" || true
        done <<<"$stale"
    fi

    echo "🔌 Attaching $vendor:$model at $addr" >&2
    virsh attach-device --live "$VIRSH_DOMAIN" /dev/stdin \
        <<<"$(hostdev_xml "$vendor" "$model" "$addr")"
}

check_devices() {
    local device vendor model manufacturer host attached state rc=0
    local -a matches

    for device in "${!USB_DEVICES[@]}"; do
        vendor="${USB_DEVICES[$device]%%:*}"
        model="${USB_DEVICES[$device]#*:}"
        manufacturer="${MANUFACTURERS[$device]:-}"

        echo "📻 Checking device: $device ($vendor:$model${manufacturer:+, $manufacturer})" >&2

        host="$(host_addresses "$vendor" "$model" "$manufacturer")"
        if [[ -z "$host" ]]; then
            echo "❌ $device is NOT connected to host — skipping" >&2
            rc=1
            continue
        fi
        echo "✅ $device is connected to host" >&2

        attached="$(attached_addresses "$VIRSH_DOMAIN" "$vendor" "$model")"
        state=0
        attachment_state "$attached" "$host" || state=$?

        case "$state" in
            0)
                echo "✅ $device is attached to $VIRSH_DOMAIN" >&2
                continue
                ;;
            2)
                echo "⚠️  $device is attached with a stale USB address (replugged?) — reattaching now..." >&2
                ;;
            *)
                echo "⚠️  $device is NOT attached — attaching now..." >&2
                ;;
        esac

        mapfile -t matches <<<"$host"
        if [[ ${#matches[@]} -gt 1 ]]; then
            echo "❌ $device: ${#matches[@]} host devices match $vendor:$model" \
                "(${matches[*]}); set services.kvm-usb-passthrough.manufacturers.$device" >&2
            rc=1
            continue
        fi

        if reattach_device "$vendor" "$model" "$attached" "${matches[0]}"; then
            echo "✅ $device is now attached to $VIRSH_DOMAIN" >&2

            local cb="${CALLBACKS[$device]:-}"
            if [[ -n "$cb" ]]; then
                echo "⚙️  Running callback for $device: $cb" >&2
                eval "$cb" || true
            fi
        else
            echo "❌ Failed to attach $device to $VIRSH_DOMAIN" >&2
            rc=1
        fi
    done

    return "$rc"
}

case "${1:-}" in
    loop | --loop | -l)
        while true; do
            check_devices || true
            echo "⌛ Checking again in ${SLEEP_INTERVAL}s..." >&2
            sleep "$SLEEP_INTERVAL"
        done
        ;;
    *)
        check_devices
        ;;
esac
