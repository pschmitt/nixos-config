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

# The session name shows in the status bar unless it is main (the main
# layout leaves it out); this applies when a session is created
layout_for() {
  if [[ "$1" == "main" ]]
  then
    echo main
  else
    echo default
  fi
}

for session in "${sessions[@]}"
do
  zellij attach --create-background "$session" \
    options --default-layout "$(layout_for "$session")" >/dev/null 2>&1 || true
done

session="${1:-main}"
exec zellij attach --create "$session" \
  options --default-layout "$(layout_for "$session")"
