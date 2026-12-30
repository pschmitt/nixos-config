#!/usr/bin/env bash

# Build the systems of hosts on an rworker and push what is new to the S3 cache,
# so that their upgrades only download and switch.

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] HOST...

Build nixosConfigurations.HOST of a pushed nixos-config commit on an rworker,
push every path that was built there to the S3 cache and remove the worker.
Hosts must have the worker's architecture (x86_64). Prints one line per step.

Options:
  -r, --rev REV            nixos-config commit (default: origin/main)
  -o, --override IN=REF    Use REF for the input IN, for instance a project's
                           commit that is not bumped yet: the bump then finds
                           everything built. Repeatable.
  -w, --worker NAME        Use this worker and leave it running
  --agent-id ID            Concord agent id for the worker (default:
                           \$CONCORD_AGENT_ID)
  --repo DIR               nixos-config checkout (default: \$NIXOS_CONFIG or
                           ~/devel/private/pschmitt/nixos-config.git)
  --timeout SECONDS        Give up after this long (default: 3000)
  -h, --help               Show this help
EOF
}

log() {
  printf '%s prebuild: %s\n' "$(date +%H:%M:%S)" "$*"
}

# The program for the worker: evaluates and builds all hosts at the same time
# (what they share is built once), then pushes what no cache has signed.
remote_script() {
  cat <<'EOF'
set -uo pipefail
flake="$1"
hosts="$2"
shift 2
mkdir -p ~/systems
pids=()
for host in $hosts
do
  nix build --accept-flake-config -L --max-jobs auto -o ~/systems/"$host" "$@" \
    "$flake#nixosConfigurations.$host.config.system.build.toplevel" &
  pids+=("$!")
done
rc=0
for pid in "${pids[@]}"
do
  wait "$pid" || rc=1
done
[[ "$rc" -eq 0 ]] || { echo "PREBUILD failed"; exit 1; }
nix path-info -r --json ~/systems/* |
  jq -r 'if type == "array" then .[] else to_entries[] | .value + {path: .key} end
         | select((.signatures // []) == []) | .path' > ~/built.txt
echo "PREBUILD built $(wc -l < ~/built.txt) paths"
[[ -s ~/built.txt ]] || exit 0
niks3 push --stdin < ~/built.txt > ~/push.log 2>&1 || { tail -5 ~/push.log; echo "PREBUILD push failed"; exit 1; }
echo "PREBUILD pushed"
EOF
}

main() {
  local rev="" worker="" keep="" timeout=3000 repo agent="${CONCORD_AGENT_ID:-}"
  local -a overrides=()
  repo="${NIXOS_CONFIG:-$HOME/devel/private/pschmitt/nixos-config.git}"

  while [[ -n "${1:-}" ]]
  do
    case "$1" in
      -h|--help)
        usage
        return 0
        ;;
      -r|--rev)
        rev="${2:?}"
        shift 2
        ;;
      -o|--override)
        overrides+=(--override-input "${2%%=*}" "${2#*=}")
        shift 2
        ;;
      -w|--worker)
        worker="${2:?}"
        keep=1
        shift 2
        ;;
      --agent-id)
        agent="${2:?}"
        shift 2
        ;;
      --repo)
        repo="${2:?}"
        shift 2
        ;;
      --timeout)
        timeout="${2:?}"
        shift 2
        ;;
      -*)
        printf 'Unknown option %s\n' "$1" >&2
        usage >&2
        return 2
        ;;
      *)
        break
        ;;
    esac
  done

  if [[ "$#" -eq 0 ]]
  then
    usage >&2
    return 2
  fi

  if [[ -z "$rev" ]]
  then
    git -C "$repo" fetch -q || return 1
    rev="origin/main"
  fi
  # A flake reference needs the whole hash
  rev="$(git -C "$repo" rev-parse --verify "${rev}^{commit}")" || return 1

  if [[ -z "$worker" ]]
  then
    worker="$(rworker up --ttl 2h --topic "systems for a deploy: $*" ${agent:+--agent-id "$agent"} --json 2>/dev/null | jq -r '.name // empty')"
    if [[ -z "$worker" ]]
    then
      printf 'No worker\n' >&2
      return 1
    fi
  fi
  log "$* at ${rev:0:9} on $worker"

  local script job rc=0
  script="$(mktemp)"
  remote_script > "$script"
  rworker cp "$script" "${worker}:prebuild.sh" >/dev/null 2>&1 || rc=1
  rm -f "$script"
  if [[ "$rc" -eq 0 ]]
  then
    local line
    line="bash ~/prebuild.sh $(printf '%q ' "github:pschmitt/nixos-config/$rev" "$*" "${overrides[@]}")"
    job="$(rworker start "$worker" --topic "build and push: $*" -- "$line" 2>/dev/null | grep -o 'job-[A-Za-z0-9_-]*' | tail -n 1)"
    rworker wait "$worker" "$job" --timeout "$timeout" --lines 60 2>&1 | grep -E '^PREBUILD|error:' | cut -c1-200
    rc="${PIPESTATUS[0]}"
  fi
  if [[ -z "$keep" ]]
  then
    rworker down "$worker" >/dev/null 2>&1
  fi
  if [[ "$rc" -eq 0 ]]
  then
    log "done"
  else
    log "failed (rc $rc); the hosts would build it themselves"
  fi
  return "$rc"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]
then
  main "$@"
fi

# vim: set ft=sh et ts=2 sw=2 :
