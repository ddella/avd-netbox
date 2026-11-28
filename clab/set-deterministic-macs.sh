# #!/bin/sh
# ---
# # Deterministic MAC assignment for all data interfaces (eth1, eth2, ...)
# # Skips lo and eth0 (mgmt)

# base_prefix="02:00:00:00"   # locally administered/unicast prefix

# for iface in $(ls /sys/class/net | grep -E '^eth[1-9][0-9]*$' | sort -V); do
#   idx=$(echo "$iface" | sed 's/eth//')  # extract number (e.g. eth3 -> 3)

#   # build last two octets deterministically from idx
#   last_octet1=$(printf "%02x" $(( idx / 256 )))
#   last_octet2=$(printf "%02x" $(( idx % 256 )))

#   mac="$base_prefix:$last_octet1:$last_octet2"

#   echo "Assigning $mac to $iface"
#   ip link set dev "$iface" address "$mac"
# done
# ---
#
# Deterministically assign MACs to interfaces
# - Excludes lo and eth0 (mgmt)
# - Teams: assigns MAC to master only (slaves inherit)
# - Standalone ethX: assigns MAC directly
#
# ✅ Behaviour

# - team0 (master): gets deterministic MAC
# - eth1/eth2/eth3 (slaves): inherit from team0 (script skips them)
# - standalone ethX (not enslaved to team): gets its own deterministic MAC
# - lo / eth0: always ignored

BASE_OUI="02:00:00"

hash_suffix() {
    local input="$1"
    # Deterministic 3-byte suffix from hostname+ifname
    echo $(echo -n "$input" | sha1sum | awk '{print $1}' | cut -c1-6 \
      | sed 's/\(..\)/\1:/g;s/:$//')
}

for ifname in $(ls /sys/class/net/ | grep -Ev '^(lo|eth0)$'); do
    # Skip slaves (already inherit team master’s MAC)
    if [ -L "/sys/class/net/$ifname/master" ]; then
        echo "Skipping slave $ifname (inherits from team master)"
        continue
    fi

    suffix=$(hash_suffix "$(hostname)-$ifname")
    mac="${BASE_OUI}:${suffix}"

    echo "Assigning $mac to $ifname"
    ip link set dev "$ifname" address "$mac"
done
# ---
# #
# # Deterministically assign MACs to team interfaces
# # - Based on container hostname + team index
# # - Slaves (ethX) will inherit master's MAC automatically
# #

# # Base OUI (locally administered unicast range)
# BASE_OUI="02:00:00"

# # Convert a string (hostname+ifname) to a 3-byte hex suffix
# hash_suffix() {
#     local input="$1"
#     # Take sha1 of string, grab first 3 bytes
#     echo $(echo -n "$input" | sha1sum | awk '{print $1}' | cut -c1-6 \
#           | sed 's/\(..\)/\1:/g;s/:$//')
# }

# # Iterate over all team interfaces
# for ifname in $(ls /sys/class/net/ | grep ^team); do
#     suffix=$(hash_suffix "$(hostname)-$ifname")
#     mac="${BASE_OUI}:${suffix}"

#     echo "Assigning $mac to $ifname"
#     ip link set dev "$ifname" address "$mac"
# done
# ---
