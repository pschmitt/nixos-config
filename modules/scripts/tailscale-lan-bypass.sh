# NetworkManager dispatcher: keep directly attached subnets off the Tailscale
# accepted-route table. Called as: tailscale-lan-bypass PRIORITY SUBNET...
prio=$1
shift

for subnet in "$@"
do
  attached=$(ip -4 route show table main root "$subnet" scope link)
  have=$(ip -4 rule show to "$subnet" pref "$prio")

  if [[ -n $attached && -z $have ]]
  then
    ip -4 rule add to "$subnet" lookup main pref "$prio"
  elif [[ -z $attached && -n $have ]]
  then
    ip -4 rule del to "$subnet" lookup main pref "$prio"
  fi
done
