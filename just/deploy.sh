#!/usr/bin/env bash
# just deploy [HOST] [ARGS...]: deploy the working tree, see scripts/yup.sh.
# Without HOST it switches the local machine.

set -euo pipefail

target_host="${1:-}"
shift || true

exec "$(dirname "$0")/../scripts/yup.sh" --dirty ${target_host:+"$target_host"} -- "$@"

# vim: set ft=sh et ts=2 sw=2 :
