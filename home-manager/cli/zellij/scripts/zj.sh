# Start or attach the zellij counterpart of the tmux setup: sessions main and
# bg (plus scratchpad with a GUI) exist in the background, then attach main or
# the session given. -D detaches the session's other clients first, like
# `tmux new -A -D` (zjad: zj -D main, the counterpart of tmad).

usage() {
  echo "Usage: ${0##*/} [-D] [SESSION]"
}

# A client that gets SIGHUP detaches (on_force_close "detach" in config.kdl)
detach_clients() {
  local session="$1" pid arg
  local -a argv
  while read -r pid
  do
    [[ "$pid" != "$$" ]] || continue
    mapfile -d '' -t argv < "/proc/${pid}/cmdline" 2>/dev/null || continue
    # The session's server runs as `zellij --server SOCKET`
    [[ " ${argv[*]} " != *" --server "* ]] || continue
    for arg in "${argv[@]:1}"
    do
      if [[ "$arg" == "$session" ]]
      then
        kill -HUP "$pid" 2>/dev/null || true
        break
      fi
    done
  done < <(pgrep -u "$(id -u)" -x zellij)
}

detach=""
while [[ -n "${1:-}" ]]
do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    -D | --detach-others)
      detach=1
      shift
      ;;
    -*)
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if [[ -n "${ZELLIJ:-}" ]]
then
  echo "Already inside zellij (session ${ZELLIJ_SESSION_NAME:-?})" >&2
  exit 1
fi

sessions=(main bg)
if [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]
then
  sessions+=(scratchpad)
fi

for session in "${sessions[@]}"
do
  zellij attach --create-background "$session" >/dev/null 2>&1 || true
done

session="${1:-main}"
if [[ -n "$detach" ]]
then
  detach_clients "$session"
fi

exec zellij attach --create "$session"
