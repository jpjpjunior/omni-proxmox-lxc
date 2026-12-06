#!/bin/bash
# Installs an nftables firewall inside the Omni LXC container.
#
# Design: input policy drop, with SSH and the Omni service ports only
# reachable from TRUSTED_CIDRS (IPv4). Output stays open (Omni needs
# HTTPS egress to GitHub / factory.talos.dev, DNS, NTP).
#
# Omni listens on (see launch-omni.sh):
#   TCP 443   UI / API / gRPC          (--bind-addr)
#   TCP 8090  machine API              (--machine-api-bind-addr)
#   TCP 8091  Talos event sink         (--event-sink-port)
#   TCP 8100  Kubernetes proxy         (--k8s-proxy-bind-addr)
#   UDP 50180 SideroLink WireGuard     (--siderolink-wireguard-advertised-addr)
#
# The ruleset is written to /etc/nftables.conf and applied as a single
# nft transaction (flush + add), so an established SSH session used for
# provisioning can never be cut off mid-apply. Idempotent: reruns simply
# replace the table.
set -euo pipefail

: "${FIREWALL_ENABLED:?FIREWALL_ENABLED must be set to true or false}"
: "${TRUSTED_CIDRS:?TRUSTED_CIDRS must be set (space-separated IPv4 CIDRs)}"

if [ "$FIREWALL_ENABLED" != "true" ]; then
  echo "Firewall disabled: removing the omni_fw table if present..."
  nft delete table inet omni_fw 2>/dev/null || true
  if command -v systemctl >/dev/null 2>&1; then
    systemctl disable --now nftables >/dev/null 2>&1 || true
  fi
  echo "Firewall disabled."
  exit 0
fi

if ! command -v nft >/dev/null 2>&1; then
  echo "Installing nftables..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq nftables >/dev/null
fi

# Join the space-separated CIDR list into nft set element syntax
# (comma-separated), tolerating extra whitespace in the input.
SET_ELEMENTS="$(printf '%s\n' $TRUSTED_CIDRS | sed '/^$/d' | paste -sd, -)"

CONF="/etc/nftables.conf"
cat > "$CONF" <<EOF
#!/usr/sbin/nft -f
# Managed by Terraform (omni-proxmox-lxc). Rerun tofu apply to update.
flush ruleset

table inet omni_fw {
  set trusted {
    type ipv4_addr
    flags interval
    elements = { ${SET_ELEMENTS} }
  }

  chain input {
    type filter hook input priority filter; policy drop;

    iifname "lo" accept
    ct state invalid drop
    ct state established,related accept

    ip protocol icmp accept
    meta l4proto ipv6-icmp accept

    # SSH - provisioning and administration
    ip saddr @trusted tcp dport 22 ct state new accept

    # Omni UI / API / gRPC, machine API, event sink, Kubernetes proxy
    ip saddr @trusted tcp dport { 443, 8090, 8091, 8100 } accept

    # SideroLink WireGuard (Talos machines)
    ip saddr @trusted udp dport 50180 accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
  }

  chain output {
    type filter hook output priority filter; policy accept;
  }
}
EOF

# Syntax-check first, then apply. Both are read from the same file; the
# check never touches the live ruleset, so it cannot break connectivity.
nft -c -f "$CONF"
nft -f "$CONF"

# Make the ruleset survive container reboots. The Ubuntu image ships the
# nftables.service unit; enabling it re-applies /etc/nftables.conf on boot.
systemctl enable nftables >/dev/null 2>&1 || true

echo "nftables ruleset applied from ${CONF}: input policy drop, SSH + Omni ports limited to trusted CIDRs."
