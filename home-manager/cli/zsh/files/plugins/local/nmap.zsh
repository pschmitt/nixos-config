
# nmap
if (( ! $+commands[nmap] ))
then
  alias nmap=nmap-for-poor-people
  return
fi

if (( $+commands[grc] ))
then
  alias nmap="grc nmap"
fi
