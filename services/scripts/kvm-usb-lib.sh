#!/usr/bin/env bash
# shellcheck shell=bash
# Shared by kvm-usb-ensure-passthrough and kvm-usb-replug.
# MANUFACTURERS, USB_DEVICES and VIRSH_DOMAIN are injected by the Nix
# wrapper — do not define them here.

# Root of the sysfs tree; overridable so the tests can use a fake one.
SYSFS_ROOT="${KVM_USB_SYSFS:-/sys}"

# When non-empty, scan_host only records host devices whose vendor:product
# is a key of this array (the watchdog fills it, the replug tool scans all).
declare -A CONFIGURED_IDS=()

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

# Reads the first line of a file into the variable named by $1 using bash
# builtins only (no fork). Returns 1 if the file is missing or empty.
read_sysfs() {
    local -n _read_out="$1"
    _read_out=""
    [[ -r "$2" ]] || return 1
    IFS= read -r _read_out <"$2" || [[ -n "$_read_out" ]]
}

# One sysfs scan, builtins only: fills the parallel arrays HOST_VID,
# HOST_PID, HOST_MAN (manufacturer, may be empty) and HOST_ADDR ("bus:dev").
scan_host() {
    local dev vid pid man bus num

    HOST_VID=()
    HOST_PID=()
    HOST_MAN=()
    HOST_ADDR=()

    for dev in "$SYSFS_ROOT"/bus/usb/devices/*; do
        read_sysfs vid "$dev/idVendor" || continue
        read_sysfs pid "$dev/idProduct" || continue
        if [[ ${#CONFIGURED_IDS[@]} -gt 0 && -z "${CONFIGURED_IDS[$vid:$pid]+x}" ]]; then
            continue
        fi
        read_sysfs bus "$dev/busnum" || continue
        read_sysfs num "$dev/devnum" || continue
        man=""
        read_sysfs man "$dev/manufacturer" || true

        HOST_VID+=("$vid")
        HOST_PID+=("$pid")
        HOST_MAN+=("$man")
        HOST_ADDR+=("$bus:$num")
    done
}

# Prints one "bus:device" line per scanned host device (see scan_host)
# matching vendor:product and, when given, the manufacturer string (to tell
# apart devices that share a vendor:product, such as two FT232-based
# gadgets).
host_addresses_cached() {
    local vendor="$1" model="$2" manufacturer="${3:-}" i

    for i in "${!HOST_VID[@]}"; do
        [[ "${HOST_VID[i]}" == "$vendor" ]] || continue
        [[ "${HOST_PID[i]}" == "$model" ]] || continue
        if [[ -n "$manufacturer" ]]; then
            [[ "${HOST_MAN[i]}" == "$manufacturer" ]] || continue
        fi
        echo "${HOST_ADDR[i]}"
    done
}

# Same, with a fresh scan.
host_addresses() {
    scan_host
    host_addresses_cached "$@"
}

# Prints "vendor product bus:device" (vendor and product as libvirt writes
# them, 0x....; "-" when no address is recorded) per USB hostdev of the
# domain. One dumpxml, one yq and one jq for all devices. Fails (non-zero)
# when the XML cannot be read, so the caller can leave everything alone.
attached_table() {
    local domain="$1"
    virsh dumpxml --domain "$domain" |
        yq --input-format xml --output-format json |
        jq -er '[
            .domain.devices |
            if (.hostdev | type == "array") then .hostdev[] else .hostdev end |
            select(.["+@type"] == "usb").source |
            "\(.vendor["+@id"]) \(.product["+@id"]) " + (
                if .address then
                    "\(.address["+@bus"] | tonumber):\(.address["+@device"] | tonumber)"
                else "-" end
            )
        ] | join("\n")'
}

# Prints the bus:device column of the attached_table rows ($1) for
# vendor:product ($2, $3).
table_addresses() {
    local table="$1" want_vendor="0x$2" want_product="0x$3" vendor product addr

    while read -r vendor product addr; do
        if [[ "$vendor" == "$want_vendor" && "$product" == "$want_product" ]]; then
            echo "$addr"
        fi
    done <<<"$table"
    return 0
}

# Succeeds when the line $1 is in the newline separated list $2.
line_in_list() {
    [[ $'\n'"$2"$'\n' == *$'\n'"$1"$'\n'* ]]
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
        line_in_list "$addr" "$host" && return 0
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

# Prints the attached "bus:device" addresses that no host device has any
# more (entries without a recorded address are left alone).
stale_addresses() {
    local attached="$1" host="$2" addr

    [[ -z "$attached" ]] && return 0

    while IFS= read -r addr; do
        [[ "$addr" == "-" ]] && continue
        line_in_list "$addr" "$host" && continue
        echo "$addr"
    done <<<"$attached"
}

# Detach the hostdev entries of vendor:product at the given addresses.
detach_addresses() {
    local vendor="$1" model="$2" addrs="$3" old

    [[ -z "$addrs" ]] && return 0

    while IFS= read -r old; do
        [[ "$old" == "-" ]] && continue
        echo "🔌 Detaching $vendor:$model at $old" >&2
        virsh detach-device --live "$VIRSH_DOMAIN" /dev/stdin \
            <<<"$(hostdev_xml "$vendor" "$model" "$old")" || true
    done <<<"$addrs"
}

# Detach the given stale entries, then attach the device at its current
# address. Addressing every hostdev explicitly keeps libvirt from refusing
# when several host devices share the vendor:product.
reattach_device() {
    local vendor="$1" model="$2" stale="$3" addr="$4"

    detach_addresses "$vendor" "$model" "$stale"

    echo "🔌 Attaching $vendor:$model at $addr" >&2
    virsh attach-device --live "$VIRSH_DOMAIN" /dev/stdin \
        <<<"$(hostdev_xml "$vendor" "$model" "$addr")"
}

# Manufacturer filter configured for a vendor:product, if any.
manufacturer_for_id() {
    local id="$1" name
    for name in "${!USB_DEVICES[@]}"; do
        if [[ "${USB_DEVICES[$name]}" == "$id" && -n "${MANUFACTURERS[$name]:-}" ]]; then
            echo "${MANUFACTURERS[$name]}"
            return 0
        fi
    done
}

# Re-plug one vendor:product: detach every hostdev the domain has for it and
# attach the host device at its current address.
replug_id() {
    local id="$1" vendor model manufacturer host attached
    local -a matches

    if [[ ! "$id" =~ ^([0-9A-Fa-f]{4}):([0-9A-Fa-f]{4})$ ]]; then
        echo "❌ Invalid USB ID: $id (expected vendor:product, e.g. 0403:6001)" >&2
        return 2
    fi
    vendor="${BASH_REMATCH[1],,}"
    model="${BASH_REMATCH[2],,}"
    manufacturer="$(manufacturer_for_id "$vendor:$model")"

    host="$(host_addresses "$vendor" "$model" "$manufacturer")"
    if [[ -z "$host" ]]; then
        echo "❌ $vendor:$model${manufacturer:+ ($manufacturer)} is not connected to the host" >&2
        return 1
    fi

    mapfile -t matches <<<"$host"
    if [[ ${#matches[@]} -gt 1 ]]; then
        echo "❌ ${#matches[@]} host devices match $vendor:$model (${matches[*]});" \
            "set services.kvm-usb-passthrough.manufacturers for it" >&2
        return 1
    fi

    attached="$(attached_addresses "$VIRSH_DOMAIN" "$vendor" "$model")"
    reattach_device "$vendor" "$model" "$attached" "${matches[0]}"
}
