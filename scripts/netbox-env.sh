#!/usr/bin/env zsh

# scripts/netbox-env.sh — usage: source scripts/netbox-env.sh
export NETBOX_API=https://netbox.kloud.lan
printf 'NetBox token: '
read -rs NETBOX_TOKEN; echo
export NETBOX_TOKEN
