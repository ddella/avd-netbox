#!/usr/bin/env zsh

# scripts/netbox-env.sh — usage: source scripts/netbox-env.sh
# Optional. NETBOX_TOKEN overrides the vault token (nb_inventory.yml + scripts);
# NETBOX_API overrides api_endpoint (scripts only). unset NETBOX_TOKEN to go back to the vault.
export NETBOX_API=https://netbox.kloud.lan
printf 'NetBox token: '
read -rs NETBOX_TOKEN; echo
export NETBOX_TOKEN
