# NetworkManager dispatcher: keep directly attached subnets off the Tailscale
# accepted-route table. Called as: tailscale-lan-bypass PRIORITY SUBNET...
# A subnet counts as attached when the main table holds exactly that prefix
# as an on-link route (no gateway), so a smaller network inside it does not.
prio=$1
shift

for subnet in "$@"
do
  family=-4
  if [[ $subnet == *:* ]]
  then
    family=-6
  fi

  attached=
  if ip -j "$family" route show table main exact "$subnet" | jq -e \
    'any(.[]; .dev != null and .gateway == null and .nexthops == null)' \
    >/dev/null
  then
    attached=1
  fi
  have=$(ip "$family" rule show to "$subnet" pref "$prio")

  if [[ -n $attached && -z $have ]]
  then
    ip "$family" rule add to "$subnet" lookup main pref "$prio"
  elif [[ -z $attached && -n $have ]]
  then
    ip "$family" rule del to "$subnet" lookup main pref "$prio"
  fi
done
