#!/usr/bin/env bash
# shellcheck shell=bash
# USB_DEVICES, MANUFACTURERS, CALLBACKS, VIRSH_DOMAIN and SLEEP_INTERVAL are
# injected by the Nix wrapper, the helpers come from kvm-usb-lib.sh — do not
# define them here.

check_devices() {
    local device vendor model manufacturer host attached stale state rc=0
    local -a matches

    for device in "${!USB_DEVICES[@]}"; do
        vendor="${USB_DEVICES[$device]%%:*}"
        model="${USB_DEVICES[$device]#*:}"
        manufacturer="${MANUFACTURERS[$device]:-}"

        echo "📻 Checking device: $device ($vendor:$model${manufacturer:+, $manufacturer})" >&2

        host="$(host_addresses "$vendor" "$model" "$manufacturer")"
        attached="$(attached_addresses "$VIRSH_DOMAIN" "$vendor" "$model")"

        if [[ -z "$host" ]]; then
            echo "❌ $device is NOT connected to host — skipping" >&2
            # Unplugged, or re-enumerated under its other ID (the Coral
            # switches from 1a6e:089a to 18d1:9302 once initialised): the
            # guest keeps a dead device until its hostdev entry is removed.
            stale="$(stale_addresses "$attached" "")"
            if [[ -n "$stale" ]]; then
                echo "⚠️  $device left the host but is still attached — detaching" >&2
                detach_addresses "$vendor" "$model" "$stale"
            fi
            rc=1
            continue
        fi
        echo "✅ $device is connected to host" >&2

        state=0
        attachment_state "$attached" "$host" || state=$?

        case "$state" in
            0)
                echo "✅ $device is attached to $VIRSH_DOMAIN" >&2
                # Drop leftover entries from earlier addresses
                stale="$(stale_addresses "$attached" "$host")"
                if [[ -n "$stale" ]]; then
                    echo "⚠️  $device has leftover entries at old addresses — detaching" >&2
                    detach_addresses "$vendor" "$model" "$stale"
                fi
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
