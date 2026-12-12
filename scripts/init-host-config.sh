#!/usr/bin/env bash

usage() {
  echo "Usage: $(basename "$0") [--force] [--openstack|--openstack-legacy|--oci|--edge|--laptop] NEW_HOSTNAME"
}

main() {
  local FORCE=${FORCE:-}
  local NEW_HOSTNAME=${NEW_HOSTNAME:-}
  local TEMPLATE_TYPE=${TEMPLATE_TYPE:-openstack-wiit}
  local private_root="${PRIVATE_CONFIG_DIR:-${PWD}/private}"

  while [[ -n $* ]]
  do
    case "$1" in
      -h|--help|-\?)
        usage
        return 0
        ;;
      -f|--force)
        FORCE=1
        shift
        ;;
      --oci)
        TEMPLATE_TYPE="oci"
        shift
        ;;
      --openstack)
        TEMPLATE_TYPE="openstack-wiit"
        shift
        ;;
      --openstack-leg*)
        TEMPLATE_TYPE="openstack-legacy"
        shift
        ;;
      --edge)
        TEMPLATE_TYPE="edge-inference"
        shift
        ;;
      --laptop)
        TEMPLATE_TYPE="laptop"
        shift
        ;;
      -*)
        echo "Error: Unknown option '$1'." >&2
        usage >&2
        return 2
        ;;
      *)
        break
        ;;
    esac
  done

  NEW_HOSTNAME="$1"

  if [[ -z "$NEW_HOSTNAME" ]]
  then
    echo "Error: No hostname provided." >&2
    usage >&2
    return 2
  fi

  if [[ ! -d "./templates/nix/${TEMPLATE_TYPE}" ]]
  then
    echo "Error: No template '${TEMPLATE_TYPE}' under ./templates/nix." >&2
    return 1
  fi

  if [[ ! -x "${private_root}/secrets/sops-init.sh" || ! -x "${private_root}/secrets/ssh-gen-known-hosts.sh" ]]
  then
    echo "Error: private configuration is missing at ${private_root}. Check out nixos-config-private there or set PRIVATE_CONFIG_DIR." >&2
    return 1
  fi

  # nix config
  local DEST="./hosts/${NEW_HOSTNAME}"

  if [[ -d "$DEST" ]]
  then
    if [[ -n "$FORCE" ]]
    then
      rm -rf "$DEST"
    else
      echo "Error: Config for '$NEW_HOSTNAME' already exists." >&2
      return 1
    fi
  fi

  cp -vaL "./templates/nix/${TEMPLATE_TYPE}" "$DEST"
  # Templates that pin the hostname carry a placeholder.
  find "$DEST" -type f -name '*.nix' -exec sed -i "s#\${REPLACEME}#${NEW_HOSTNAME}#g" {} +
  NIXOS_CONFIG_DIR="$PWD" "$private_root/secrets/sops-init.sh" "$NEW_HOSTNAME"
  NIXOS_CONFIG_DIR="$PWD" "$private_root/secrets/ssh-gen-known-hosts.sh"

  # tofu config
  case "$TEMPLATE_TYPE" in
    laptop)
      echo "Template '$TEMPLATE_TYPE' does not support tofu configuration."
      return 0
      ;;
  esac

  if [[ "$TEMPLATE_TYPE" == "edge-inference" ]]
  then
    # Edge guests are created outside of tofu (OpenStack project of the site)
    # and installed in place; only the private host module is needed.
    local private_host="${private_root}/hosts/${NEW_HOSTNAME}.nix"
    if [[ ! -e "$private_host" ]]
    then
      sed "s#\${REPLACEME}#${NEW_HOSTNAME}#g" "${private_root}/templates/nix/edge-inference.nix" \
        > "$private_host"
      echo "Fill in the site values in $private_host"
    fi

    echo "Config created for $NEW_HOSTNAME"
    echo "Add it to hostConfigs in flake.nix and, once the guest has an address,"
    echo "to the unlock controller in ${private_root}/services/edif-controller.nix."
    return 0
  fi

  if [[ ! -f "${private_root}/templates/tofu/${TEMPLATE_TYPE}/host.tf" ]]
  then
    echo "Error: No private Tofu template for '${TEMPLATE_TYPE}' under ${private_root}." >&2
    return 1
  fi

  local TOFU_DIR="${private_root}/tofu"
  TOFU_CONF="${TOFU_DIR}/${NEW_HOSTNAME}.tf"
  sed "s#\${REPLACEME}#${NEW_HOSTNAME}#g" "${private_root}/templates/tofu/${TEMPLATE_TYPE}/host.tf" \
    > "$TOFU_CONF"
  tofu fmt "$TOFU_CONF"

  echo "Config created for $NEW_HOSTNAME"
  echo "To deploy, run this from ${private_root}:"
  echo "just tofu init && just tofu apply -target=module.nix-${NEW_HOSTNAME}"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  cd "$(cd "$(dirname "$0")/.." >/dev/null 2>&1; pwd -P)" || exit 9

  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
