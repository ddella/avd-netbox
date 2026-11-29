#!/bin/bash
# Creates the VRFs on all Linux hosts in DC1
# Test endpoints
#   dc1-host1/dc1-host2: LACP bond to an MLAG pair, VLAN 110 + 120.
#   dc1-host3: single access port in VLAN 110 on leaf3a.

CMD1=' \
create_vrf --create 110 team0 10.10.110.101/24 10.10.110.1; \
create_vrf --create 120 team0 10.10.120.101/24 10.10.120.1; \
'

CMD2=' \
create_vrf --create 110 team0 10.10.110.102/24 10.10.110.1; \
create_vrf --create 120 team0 10.10.120.102/24 10.10.120.1; \
'

CMD3=' \
create_vrf --create 110 eth1 10.10.110.103/24 10.10.110.1; \
create_vrf --create 120 eth1 10.10.120.103/24 10.10.120.1; \
'

configure_host() {
  local host="$1"
  local cmd="$2"
  local username="daniel"

  echo "🛠️  Configuring Ethernet interface(s) on host: ${host}"
  # if ! ssh "${username}@${host}" "cd /home/${username} && $cmd"; then
  if ! ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "${username}@${host}" "cd /home/${username} && $cmd"; then
    echo "❌ Error configuring ${host}"
  else
    echo "✅ Completed ${host} configuration"
  fi
}

configure_host "dc1-host1" "$CMD1"
configure_host "dc1-host2" "$CMD2"
configure_host "dc1-host3" "$CMD3"
