# NetworkManager dispatcher: keep directly attached subnets off the Tailscale
# accepted-route table. Called as: tailscale-lan-bypass PRIORITY SUBNET...
# MULLVAD_BIN (optional): while Mullvad is connected, leave the rules alone so
# the Tailscale route stays a fallback (Mullvad's firewall blocks the LAN).
prio=$1
shift

vpn_up=
if [[ -n ${MULLVAD_BIN:-} ]] && "$MULLVAD_BIN" status 2>/dev/null | grep -q '^Connected'
then
  vpn_up=1
fi

for subnet in "$@"
do
  attached=
  if [[ -z $vpn_up ]]
  then
    attached=$(ip -4 route show table main root "$subnet" scope link)
  fi
  have=$(ip -4 rule show to "$subnet" pref "$prio")

  if [[ -n $attached && -z $have ]]
  then
    ip -4 rule add to "$subnet" lookup main pref "$prio"
  elif [[ -z $attached && -n $have ]]
  then
    ip -4 rule del to "$subnet" lookup main pref "$prio"
  fi
done
