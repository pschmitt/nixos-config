#!/usr/bin/env bash

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] [HOST...] [-- EXTRA-ARGS...]

Update NixOS hosts from the nixos-config repository.

Without HOST, switch this machine to the local checkout: switch it to the
main branch, pull, then build and activate it with nh.

With HOST, restart nixos-upgrade.service on each host (the pushed main
branch from GitHub) and follow its log. Several hosts run in parallel.

Options:
  -d, --dirty      Deploy the working tree as it is, uncommitted changes
                   included: no git switch or pull locally, and remote
                   hosts build the copied tree instead of GitHub
                   (-t, --tree are aliases). Uncommitted or unpushed
                   changes in the private checkout are included too
      --no-private Build the private input pinned in flake.lock even when
                   the private checkout has local changes
  -u, --update     Update the flake inputs of the checkout first (implies
                   --dirty for remote hosts). The lock file is not committed
  -L, --print-build-logs
                   Print full build logs, like nix build -L (not for
                   nixos-upgrade.service runs: see its journal instead)
      --reboot     Reboot each host after a successful update
      --poweroff   Power off each host afterwards, even if the update failed.
                   Outside tmux it runs in a new tmux session, so a dropped
                   SSH connection does not stop it
  -h, --help       Show this help message

EXTRA-ARGS go to nh os switch (for example --show-trace). With
--store-path PATH, the prebuilt closure is activated with nixos-rebuild.

The checkout is NIXOS_CONFIG_DIR, the repository this script lives in,
/etc/nixos or ~/devel/private/pschmitt/nixos-config.git, in this order. The
private checkout is PRIVATE_CONFIG_DIR or nixos-config-private.git next to it.
EOF
}

# sops-install-secrets prints the SSH-derived GPG/age fingerprints during
# activation. They are public identifiers, but they end up in agent
# transcripts, so mask them.
redact_identifiers() {
  sed -E \
    -e 's/(with fingerprint )[[:alnum:]]+/\1<redacted>/' \
    -e 's/age1[a-z0-9]{50,}/age1<redacted>/g'
}

find_repo_dir() {
  local script_dir

  if [[ -n "${NIXOS_CONFIG_DIR:-}" ]]
  then
    printf '%s\n' "$NIXOS_CONFIG_DIR"
    return 0
  fi

  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
  if [[ "$script_dir" != /nix/store/* && -f "${script_dir}/../flake.nix" ]]
  then
    (cd "${script_dir}/.." && pwd -P)
    return 0
  fi

  if [[ -e /etc/nixos/.git ]]
  then
    printf '%s\n' /etc/nixos
    return 0
  fi

  printf '%s\n' "$HOME/devel/private/pschmitt/nixos-config.git"
}

wait_for_network() {
  local host="github.com" port=443 tries=30

  while (( tries-- > 0 ))
  do
    if (exec 3<>"/dev/tcp/${host}/${port}") 2>/dev/null
    then
      return 0
    fi
    sleep 2
  done

  printf 'Warning: network still unreachable after waiting, proceeding anyway\n' >&2
}

checkout_main() {
  local repo_dir="$1" remote_head main_branch current_branch branch

  remote_head="$(git -C "$repo_dir" symbolic-ref --quiet --short refs/remotes/origin/HEAD || true)"
  main_branch="${remote_head#origin/}"

  if [[ -z "$main_branch" ]]
  then
    for branch in main master
    do
      if git -C "$repo_dir" show-ref --verify --quiet "refs/heads/$branch"
      then
        main_branch="$branch"
        break
      fi
    done
  fi

  if [[ -z "$main_branch" ]]
  then
    printf 'Unable to determine the repository main branch\n' >&2
    return 1
  fi

  current_branch="$(git -C "$repo_dir" branch --show-current)"
  if [[ "$current_branch" != "$main_branch" ]]
  then
    printf 'Switching %s to %s\n' "$repo_dir" "$main_branch"
    git -C "$repo_dir" switch "$main_branch" || return 1
  fi

  git -C "$repo_dir" pull --rebase --autostash
}

find_private_dir() {
  local repo_dir="$1"

  if [[ -n "${PRIVATE_CONFIG_DIR:-}" ]]
  then
    printf '%s\n' "$PRIVATE_CONFIG_DIR"
    return 0
  fi

  printf '%s/nixos-config-private.git\n' "$(dirname "$(cd "$repo_dir" && pwd -P)")"
}

# Use the private checkout instead of the locked input when it has
# uncommitted changes or commits on top of the locked revision. A checkout
# that is behind the lock (or diverged from it) would deploy older private
# config, so that keeps the lock and warns.
private_override_dir() {
  local repo_dir="$1" private_dir locked_rev head_rev

  private_dir="$(find_private_dir "$repo_dir")"
  if ! git -C "$private_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1
  then
    return 0
  fi

  if [[ -n "$(git -C "$private_dir" status --porcelain)" ]]
  then
    printf 'Including uncommitted changes of %s\n' "$private_dir" >&2
    printf '%s\n' "$private_dir"
    return 0
  fi

  locked_rev="$(jq -r '.nodes["nixos-config-private"].locked.rev // empty' "${repo_dir}/flake.lock")"
  head_rev="$(git -C "$private_dir" rev-parse HEAD)"
  if [[ -z "$locked_rev" || "$head_rev" == "$locked_rev" ]]
  then
    return 0
  fi

  if git -C "$private_dir" merge-base --is-ancestor "$locked_rev" "$head_rev" 2>/dev/null
  then
    printf 'Including commits of %s that flake.lock does not pin yet\n' "$private_dir" >&2
    printf '%s\n' "$private_dir"
    return 0
  fi

  printf 'Warning: %s is not ahead of the locked revision, using flake.lock\n' "$private_dir" >&2
}

has_store_path() {
  local arg

  for arg in "$@"
  do
    case "$arg" in
      --store-path|--store-path=*)
        return 0
        ;;
    esac
  done

  return 1
}

# Build the copied tree with nh on the machine that runs it. Activation output
# goes through redact_identifiers unless a person watches a terminal.
nh_switch_cmd() {
  local build_dir="$1" host="$2"
  shift 2

  printf 'nh os switch %q -H %q --accept-flake-config' "path:${build_dir}" "$host"
  if [[ -n "${NO_TTY:-}" ]]
  then
    printf ' --no-rom'
  fi
  if [[ "$#" -gt 0 ]]
  then
    printf ' %q' "$@"
  fi
  printf '\n'
}

deploy_local() {
  local repo_dir="$1" host="$2" build_dir cmd rc=0
  shift 2

  if has_store_path "$@"
  then
    sudo nixos-rebuild switch --no-reexec --use-substitutes "$@" 2>&1 | redact_identifiers || rc=$?
    return "$rc"
  fi

  local private_build_dir="" override=()

  build_dir="$("${repo_dir}/scripts/copy-to-nix-tmp.sh" nixos)" || return 1
  if [[ -n "$PRIVATE_DIR" ]]
  then
    private_build_dir="$("${repo_dir}/scripts/copy-to-nix-tmp.sh" --source "$PRIVATE_DIR" nixos-private)" || return 1
    override=(--override-input nixos-config-private "path:${private_build_dir}")
  fi
  cmd="$(nh_switch_cmd "$build_dir" "$host" "${override[@]}" "$@")"

  if [[ -n "${NO_TTY:-}" ]]
  then
    bash -c "$cmd" 2>&1 | redact_identifiers || rc=$?
  else
    bash -c "$cmd" || rc=$?
  fi

  rm -rf -- "$build_dir" ${private_build_dir:+"$private_build_dir"}
  return "$rc"
}

deploy_remote_tree() {
  local repo_dir="$1" host="$2" build_dir cmd rc=0
  shift 2

  if has_store_path "$@"
  then
    ssh "$host" sudo nixos-rebuild switch --no-reexec --use-substitutes "$@" 2>&1 | redact_identifiers || rc=$?
    return "$rc"
  fi

  local private_build_dir="" override=()

  build_dir="$("${repo_dir}/scripts/copy-to-nix-tmp.sh" --host "$host" nixos)" || return 1
  if [[ -n "$PRIVATE_DIR" ]]
  then
    private_build_dir="$("${repo_dir}/scripts/copy-to-nix-tmp.sh" --host "$host" --source "$PRIVATE_DIR" nixos-private)" || return 1
    override=(--override-input nixos-config-private "path:${private_build_dir}")
  fi
  NO_TTY=1
  cmd="$(nh_switch_cmd "$build_dir" "$host" "${override[@]}" "$@")"

  # The command is built (and quoted) here to run on the host.
  # shellcheck disable=SC2029
  ssh "$host" "$cmd" 2>&1 | redact_identifiers || rc=$?

  # shellcheck disable=SC2029
  ssh "$host" rm -rf -- "$build_dir" ${private_build_dir:+"$private_build_dir"}
  return "$rc"
}

# Run nixos-upgrade.service (the pushed main branch) and follow its log. The
# unit keeps running if the SSH session dies when NetworkManager restarts.
# With "poweroff" the host powers itself off, so that this does not depend on
# the connection surviving the upgrade.
upgrade_remote() {
  local host="$1" action="${2:-}" rc=0

  # shellcheck disable=SC2029
  ssh "$host" sudo bash -s -- "$action" 2>&1 <<'EOF' | redact_identifiers || rc=$?
# A lost connection must not kill this script before the poweroff
trap '' HUP PIPE
old_system="$(readlink -f /run/current-system)"
journalctl --follow --lines=0 --output=cat --unit=nixos-upgrade.service &
journal_pid=$!
rc=0
systemctl restart nixos-upgrade.service || rc=$?
sleep 1
kill "$journal_pid" 2>/dev/null
new_system="$(readlink -f /run/current-system)"
if [[ "$old_system" != "$new_system" ]]
then
  nix store diff-closures "$old_system" "$new_system"
fi
if [[ "${1:-}" == poweroff ]]
then
  systemctl poweroff
fi
exit "$rc"
EOF
  return "$rc"
}

power_action() {
  local host="$1" action="$2"

  if [[ -z "$host" ]]
  then
    # YUP_POWEROFF_COMMAND overrides the local power off (e.g. a countdown)
    if [[ "$action" == poweroff && -n "${YUP_POWEROFF_COMMAND:-}" ]]
    then
      if bash -c "$YUP_POWEROFF_COMMAND"
      then
        return 0
      fi
      printf 'YUP_POWEROFF_COMMAND failed, powering off directly\n' >&2
    fi
    sudo systemctl "$action"
    return
  fi

  # shellcheck disable=SC2029
  ssh "$host" sudo systemctl "$action"
}

# A hangup of the terminal (dropped SSH connection) would stop yup before the
# poweroff, so run it in a tmux session, which outlives the connection.
run_in_tmux() {
  local session="yupngo-$$" cmd var env_args=() attach=()

  for var in NIXOS_CONFIG_DIR PRIVATE_CONFIG_DIR SSH_AUTH_SOCK YUP_POWEROFF_COMMAND
  do
    if [[ -n "${!var:-}" ]]
    then
      env_args+=(-e "${var}=${!var}")
    fi
  done

  printf -v cmd '%q ' "$0" "$@"
  if [[ ! -t 0 || ! -t 1 ]]
  then
    attach=(-d)
  fi

  # Keep the pane of a failed run around, to see what happened
  tmux new-session "${attach[@]}" -s "$session" -c "$PWD" "${env_args[@]}" "$cmd" \; \
    set-option -w remain-on-exit failed || return 1

  if [[ "${#attach[@]}" -gt 0 ]]
  then
    printf 'Running in the background: tmux attach -t %s\n' "$session"
  fi
}

update_host() {
  local host="$1" rc=0

  if [[ -n "$DIRTY" ]]
  then
    deploy_remote_tree "$REPO_DIR" "$host" "${EXTRA_ARGS[@]}" || rc=1
  else
    upgrade_remote "$host" "$POWER_ACTION" || rc=1
    # The host already powered itself off
    if [[ "$POWER_ACTION" == poweroff ]]
    then
      return "$rc"
    fi
  fi

  # Power off unconditionally (yupngo), reboot only on success
  if [[ "$POWER_ACTION" == poweroff ]] || [[ -n "$POWER_ACTION" && "$rc" -eq 0 ]]
  then
    power_action "$host" "$POWER_ACTION"
  fi

  return "$rc"
}

update_local() {
  local rc=0

  deploy_local_tree || rc=$?

  # Power off unconditionally (yupngo), even when the update failed
  if [[ "$POWER_ACTION" == poweroff ]]
  then
    if [[ "$rc" -ne 0 ]]
    then
      printf 'Update failed (exit %s), powering off anyway\n' "$rc" >&2
    fi
    power_action "" poweroff
  fi

  return "$rc"
}

deploy_local_tree() {
  local old_system

  if [[ -z "$DIRTY" ]]
  then
    wait_for_network
    checkout_main "$REPO_DIR" || return 1
  fi

  if [[ -n "$UPDATE" ]]
  then
    nix flake update --flake "$REPO_DIR" || return 1
  fi

  old_system="$(readlink -f /run/current-system)"
  deploy_local "$REPO_DIR" "$LOCAL_HOST" "${EXTRA_ARGS[@]}" || return 1

  if [[ "$POWER_ACTION" == reboot ]]
  then
    if [[ "$old_system" == "$(readlink -f /run/current-system)" ]]
    then
      printf 'System unchanged, not rebooting\n'
      return 0
    fi
    power_action "" reboot
  fi
}

update_hosts() {
  local host pid failed=()
  local -A pids=()

  if [[ -n "$UPDATE" ]]
  then
    nix flake update --flake "$REPO_DIR" || return 1
  fi

  if [[ "${#HOSTS[@]}" -eq 1 ]]
  then
    update_host "${HOSTS[0]}"
    return
  fi

  for host in "${HOSTS[@]}"
  do
    update_host "$host" 2>&1 | sed -u "s/^/[${host}] /" &
    pids["$host"]=$!
  done

  for host in "${HOSTS[@]}"
  do
    pid="${pids[$host]}"
    if ! wait "$pid"
    then
      failed+=("$host")
    fi
  done

  if [[ "${#failed[@]}" -gt 0 ]]
  then
    printf 'Failed: %s\n' "${failed[*]}" >&2
    return 1
  fi

  printf 'Updated: %s\n' "${HOSTS[*]}"
}

main() {
  DIRTY=""
  UPDATE=""
  POWER_ACTION=""
  BUILD_LOGS=""
  NO_PRIVATE=""
  PRIVATE_DIR=""
  HOSTS=()
  LOCAL=""
  EXTRA_ARGS=()
  LOCAL_HOST="$(hostname)"
  local args=("$@")

  while [[ "$#" -gt 0 ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      -d|--dirty|-t|--tree)
        DIRTY=1
        shift
        ;;
      -u|-f|--update|--flake-update)
        UPDATE=1
        shift
        ;;
      --no-private)
        NO_PRIVATE=1
        shift
        ;;
      -L|--print-build-logs)
        BUILD_LOGS=1
        shift
        ;;
      --reboot)
        POWER_ACTION=reboot
        shift
        ;;
      --poweroff)
        POWER_ACTION=poweroff
        shift
        ;;
      --)
        shift
        EXTRA_ARGS+=("$@")
        break
        ;;
      -*)
        EXTRA_ARGS+=("$1")
        shift
        ;;
      *)
        # Never SSH into the current host: update it locally instead.
        if [[ "$1" == "$LOCAL_HOST" ]]
        then
          LOCAL=1
        else
          HOSTS+=("$1")
        fi
        shift
        ;;
    esac
  done

  if [[ "$POWER_ACTION" == poweroff && -z "${TMUX:-}" ]]
  then
    if command -v tmux >/dev/null
    then
      run_in_tmux "${args[@]}"
      return
    fi
    printf 'Warning: no tmux, a lost connection will stop the poweroff\n' >&2
  fi

  if [[ ! -t 1 ]]
  then
    NO_TTY=1
  fi

  if [[ -n "$BUILD_LOGS" ]]
  then
    EXTRA_ARGS=(--print-build-logs "${EXTRA_ARGS[@]}")
  fi

  REPO_DIR="$(find_repo_dir)"
  if ! git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1
  then
    printf 'NixOS configuration repository not found: %s\n' "$REPO_DIR" >&2
    return 1
  fi

  if [[ -n "$DIRTY" && -z "$NO_PRIVATE" ]]
  then
    PRIVATE_DIR="$(private_override_dir "$REPO_DIR")"
  fi

  if [[ "${#HOSTS[@]}" -eq 0 ]]
  then
    update_local
    return
  fi

  # Remote hosts only see a fresh lock file through the copied tree.
  if [[ -n "$UPDATE" && -z "$DIRTY" ]]
  then
    DIRTY=1
    if [[ -z "$NO_PRIVATE" ]]
    then
      PRIVATE_DIR="$(private_override_dir "$REPO_DIR")"
    fi
  fi

  if [[ -z "$DIRTY" && -n "$BUILD_LOGS" ]]
  then
    printf 'Warning: -L has no effect on nixos-upgrade.service, use --dirty for build logs\n' >&2
    EXTRA_ARGS=("${EXTRA_ARGS[@]:1}")
  fi

  if [[ -z "$DIRTY" && "${#EXTRA_ARGS[@]}" -gt 0 ]]
  then
    printf 'Extra arguments need --dirty: nixos-upgrade.service takes none\n' >&2
    return 2
  fi

  local rc=0
  update_hosts || rc=$?

  if [[ -n "$LOCAL" ]]
  then
    UPDATE=""
    update_local || rc=$?
  fi

  return "$rc"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
