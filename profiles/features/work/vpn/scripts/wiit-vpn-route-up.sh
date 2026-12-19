# OpenVPN route-up hook (with route-noexec): install the pushed routes into
# a table of our own instead of the main table. OpenVPN passes them as
# route_network_N/route_netmask_N/route_gateway_N and route_ipv6_network_N/
# route_ipv6_gateway_N, numbered from 1.
#
# Routes are bound to the tun device, so the kernel drops them when it goes
# away; there is nothing to clean up on down.

table="${WIIT_VPN_ROUTE_TABLE:?}"
dev="${dev:?}"

i=1
while true
do
  net_var="route_network_${i}"
  [[ -n "${!net_var:-}" ]] || break
  mask_var="route_netmask_${i}"
  gw_var="route_gateway_${i}"

  ip -4 route replace "${!net_var}/${!mask_var}" \
    ${!gw_var:+via "${!gw_var}"} dev "$dev" table "$table"
  i=$((i + 1))
done

i=1
while true
do
  net_var="route_ipv6_network_${i}"
  [[ -n "${!net_var:-}" ]] || break
  gw_var="route_ipv6_gateway_${i}"

  ip -6 route replace "${!net_var}" \
    ${!gw_var:+via "${!gw_var}"} dev "$dev" table "$table"
  i=$((i + 1))
done

echo "Installed $(ip -4 route show table "$table" | wc -l) IPv4 and" \
  "$(ip -6 route show table "$table" | wc -l) IPv6 routes into table $table"
