#!/usr/bin/env bash
# shellcheck shell=bash
# USB_DEVICES, CALLBACKS, VIRSH_DOMAIN and SLEEP_INTERVAL are injected
# by the Nix wrapper — do not define them here.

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

# Prints one "bus:device" line per matching device on the host.
host_addresses() {
    local _ bus dev
    # "Bus 001 Device 062: ID ..." -> "1:62"
    while read -r _ bus _ dev _; do
        echo "$((10#$bus)):$((10#${dev%:}))"
    done < <(lsusb -d "0x$1:0x$2")
}

# libvirt pins a hostdev to the bus/device address it had when it was
# attached. After a replug (or a hub reset) the device comes back with a new
# address, the domain XML still lists vendor:product, but the guest has lost
# the device. Returns 0 (attached), 1 (not attached) or 2 (stale address).
attachment_state() {
    local domain="$1" vendor="$2" model="$3" attached host addr

    attached="$(attached_addresses "$domain" "$vendor" "$model")"
    [[ -z "$attached" ]] && return 1

    host="$(host_addresses "$vendor" "$model")"
    while IFS= read -r addr; do
        # No recorded address: nothing to compare, trust libvirt
        [[ "$addr" == "-" ]] && return 0
        grep -qxF "$addr" <<<"$host" && return 0
    done <<<"$attached"

    return 2
}

device_connected_to_host() {
    local vendor="0x$1"
    local model="0x$2"
    lsusb -d "${vendor}:${model}" >/dev/null
}

check_devices() {
    local device vendor model rc=0

    for device in "${!USB_DEVICES[@]}"; do
        vendor="${USB_DEVICES[$device]%%:*}"
        model="${USB_DEVICES[$device]#*:}"

        echo "📻 Checking device: $device ($vendor:$model)" >&2

        if device_connected_to_host "$vendor" "$model"; then
            echo "✅ $device ($vendor:$model) is connected to host" >&2
        else
            echo "❌ $device ($vendor:$model) is NOT connected to host — skipping" >&2
            rc=1
            continue
        fi

        local state=0 force=()
        attachment_state "$VIRSH_DOMAIN" "$vendor" "$model" || state=$?

        case "$state" in
            0)
                echo "✅ $device is attached to $VIRSH_DOMAIN" >&2
                continue
                ;;
            2)
                echo "⚠️  $device is attached with a stale USB address (replugged?) — reattaching now..." >&2
                force=(--force)
                ;;
            *)
                echo "⚠️  $device is NOT attached — attaching now..." >&2
                ;;
        esac

        if virt-hotplug "${force[@]}" --domain "$VIRSH_DOMAIN" attach "$vendor" "$model"; then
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
