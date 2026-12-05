# Start or attach the zellij counterpart of the tmux setup: sessions main and
# bg (plus scratchpad with a GUI) exist in the background, then attach main or
# the session given.

usage() {
  echo "Usage: ${0##*/} [SESSION]"
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
esac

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

exec zellij attach --create "${1:-main}"
