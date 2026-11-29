#!/bin/sh
# ---
# Set hostname and configure lldpd to use the Interface Name for Port ID
# echo $(hostname | tr '[:upper:]' '[:lower:]') | tee /etc/hostname && hostname -F /etc/hostname
# lldpcli configure system hostname .
# lldpcli configure lldp portidsubtype ifname

CMD=' \
echo $(hostname | tr '[:upper:]' '[:lower:]') | sudo tee /etc/hostname && sudo hostname -F /etc/hostname; \
sudo lldpcli configure system hostname .; \
sudo lldpcli configure lldp portidsubtype ifname; \
'
configure_host() {
  local host="$1"
  local cmd="$2"

  echo "🛠️  Configuring LLDP hostname on ${host}"
  if ! docker exec --user daniel --workdir /home/daniel "$host" /bin/sh -c "$cmd"; then
    echo "❌ Error configuring LLDP on ${host}"
  else
    echo "✅ Completed LLDP configuration on ${host}"
  fi
}

configure_host "dc1-host1" "$CMD"
configure_host "dc1-host2" "$CMD"
configure_host "dc1-host3" "$CMD"
